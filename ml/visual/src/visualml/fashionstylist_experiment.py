"""Same-test comparison on FashionStylist (the dataset behind model_v1).

FashionStylist ships text annotations but no garment images in its public
repository, so this experiment CANNOT test visual compatibility. What it does:

* rebuilds the exact train / val / test outfits, negatives and FITB questions
  of ml/src/run_pipeline.py (seed 42) through the read-only legacy import,
* reproduces the selected logistic regression and the hybrid baseline on
  those examples,
* trains the new heads on frozen CLIP **text** embeddings of each item's own
  annotation text (title + raw colour + raw style), a stand-in for image
  embeddings that lives in the same CLIP space,
* compares everything on the same test examples, with the ablation
  metadata-only / embeddings-only / both.

It answers "does the head architecture and training code work on real outfit
labels, and does a CLIP embedding add anything over the hand-made features?",
not "does the visual model work".

Run:  python -m visualml.fashionstylist_experiment [--encoder ID]
"""

from __future__ import annotations

import argparse
import time

import numpy as np

from .common import REPORTS_DIR, cache_dir, seed_everything, visual_config, write_json
from .embed import embed_texts, load_cache, save_cache
from .encoders import load_encoder
from .experiment import EvalSet, ExperimentInput, run_experiment
from .legacy import legacy_paths, load_legacy
from .sets import Example, FitbQuestion, Item, Outfit

KIND_MAP = {"positive": "positive", "random_all": "random_all", "one_swap": "one_swap", "hard_style": "hard_style"}


def item_text(item: dict) -> str:
    parts = [item.get("title") or ""]
    if item.get("raw_color"):
        parts.append(f"colour: {item['raw_color']}")
    if item.get("raw_style"):
        parts.append(f"style: {item['raw_style']}")
    return "; ".join(p for p in parts if p)


def legacy_setup(log=print) -> dict:
    """Mirrors the first half of ml/src/run_pipeline.py main()."""
    m = load_legacy()
    cfg = m["common"].pipeline_config()
    vocab = m["common"].vocabulary_config()
    seed = cfg["seed"]
    np.random.seed(seed)
    raw = legacy_paths()["raw"] / cfg["dataset"]
    if not (raw / "download_log.json").exists():
        log("downloading FashionStylist annotation files (pinned commit, SHA-256 checked)")
        m["download_data"].download(cfg["dataset"])
    pre = m["preprocessing"].preprocess(cfg["dataset"])
    items_by_id = {item["item_id"]: item for item in pre["items"]}
    usable = [o for o in pre["outfits"] if o["exclusion_reason"] is None and o["subset"] in cfg["training_subsets"]]
    outfit_by_id = {o["outfit_id"]: o for o in pre["outfits"]}
    split_of = m["splitting"].assign_splits(usable, cfg["split_fractions"], seed)
    audit = m["splitting"].leakage_audit(usable, split_of, items_by_id)
    if audit["item_ids_shared_between_splits"]:
        raise SystemExit("Leakage: item IDs shared across splits")
    splits = {name: [o for o in usable if split_of[o["outfit_id"]] == name] for name in ("train", "val", "test")}
    data = m["training"].prepare(splits["train"], {"val": splits["val"], "test": splits["test"]}, items_by_id, vocab, cfg, seed)
    return {"m": m, "cfg": cfg, "vocab": vocab, "items_by_id": items_by_id, "outfit_by_id": outfit_by_id,
            "splits": splits, "data": data, "audit": audit}


def legacy_baselines(setup: dict, log=print) -> dict:
    """The selected LR and the hybrid, exactly as run_pipeline.py selects them."""
    m, cfg, data = setup["m"], setup["cfg"], setup["data"]
    rp, tr = m["run_pipeline"], m["training"]
    val, test = data["eval"]["val"], data["eval"]["test"]
    y_train = np.array([e["label"] for e in data["train_examples"]])

    def val_metrics(ex_scores, fitb_scores):
        labels = np.array([e["label"] for e in val["examples"]])
        return m["evaluation"].auc(labels, ex_scores), float(np.mean(rp.fitb_credits(val, fitb_scores)))

    selection, fitted = [], {}
    for set_name, names in tr.FEATURE_SETS.items():
        x_train = tr.to_matrix(data["train_rows"], names)
        x_val, x_val_fitb = tr.to_matrix(val["rows"], names), tr.to_matrix(val["fitb_rows"], names)
        for c in cfg["lr_c_grid"]:
            model = tr.StandardizedLogistic(c).fit(x_train, y_train)
            v_auc, v_fitb = val_metrics(model.decision(x_val), model.decision(x_val_fitb))
            selection.append({"feature_set": set_name, "C": c, "val_auc": v_auc, "val_fitb": v_fitb, "n_features": len(names)})
            fitted[(set_name, c)] = model
    best_per_set = {}
    for row in selection:
        current = best_per_set.get(row["feature_set"])
        if current is None or (row["val_auc"], row["val_fitb"]) > (current["val_auc"], current["val_fitb"]):
            best_per_set[row["feature_set"]] = row
    chosen = max(best_per_set.values(), key=lambda r: (round(r["val_auc"], 3), r["val_fitb"], -r["n_features"]))
    names = tr.FEATURE_SETS[chosen["feature_set"]]
    lr = fitted[(chosen["feature_set"], chosen["C"])]
    log(f"legacy LR selected: {chosen['feature_set']} C={chosen['C']} val_auc={chosen['val_auc']:.4f}")

    def lr_scores(split):
        return lr.decision(tr.to_matrix(split["rows"], names)), lr.decision(tr.to_matrix(split["fitb_rows"], names))

    engine = {s: rp.engine_scores_for(s, data["eval"][s], setup["items_by_id"], setup["outfit_by_id"], None, "normalized")
              for s in ("val", "test")}
    lr_val = lr_scores(val)
    hybrid_selection = []
    for lam in cfg["hybrid_lambda_grid"]:
        h_ex = engine["val"]["ex"][1] + np.array([rp.dart_round(lam * z) for z in lr_val[0]])
        h_fitb = engine["val"]["fitb"][1] + np.array([rp.dart_round(lam * z) for z in lr_val[1]])
        a, f = val_metrics(h_ex, h_fitb)
        hybrid_selection.append({"lambda": lam, "val_auc": a, "val_fitb": f})
    lam = max(hybrid_selection, key=lambda r: (round(r["val_auc"], 3), r["val_fitb"]))["lambda"]

    def hybrid(split_name, lr_pair):
        e = engine[split_name]
        return (e["ex"][1] + np.array([rp.dart_round(lam * z) for z in lr_pair[0]]),
                e["fitb"][1] + np.array([rp.dart_round(lam * z) for z in lr_pair[1]]))

    out = {"lr": {"val": lr_val, "test": lr_scores(test)},
           "hybrid": {"val": hybrid("val", lr_val), "test": hybrid("test", lr_scores(test))},
           "rules_engine": {"val": (engine["val"]["ex"][0], engine["val"]["fitb"][0]),
                            "test": (engine["test"]["ex"][0], engine["test"]["fitb"][0])}}
    info = {"lr_selected": chosen, "hybrid_lambda": lam, "engine_source": "python_port (Dart SDK not available here)"}
    return out, info


def to_sets(split: dict) -> EvalSet:
    """Legacy examples and FITB rows -> this package's types, same order."""
    examples = [Example(e["outfit_id"], tuple(e["slots"][k] for k in sorted(e["slots"])), e["label"],
                        KIND_MAP[e["type"]], tuple(e.get("replaced") or ())) for e in split["examples"]]
    by_question: dict[int, list] = {}
    for row in split["fitb_examples"]:
        by_question.setdefault(row["question"], []).append(row)
    questions = []
    for q_index, q in enumerate(split["questions"]):
        rows = sorted(by_question[q_index], key=lambda r: r["candidate"])
        context = tuple(v for k, v in sorted(rows[0]["slots"].items()) if k != q["slot"])
        questions.append(FitbQuestion(q["outfit_id"], context, tuple(q["candidates"]), q["answer_index"], q["slot"]))
    return examples, questions


def legacy_fitb_order(split: dict, flat_scores) -> list[np.ndarray]:
    out, by_question = [], {}
    for row, s in zip(split["fitb_examples"], flat_scores):
        by_question.setdefault(row["question"], []).append((row["candidate"], s))
    for q_index in range(len(split["questions"])):
        out.append(np.array([s for _, s in sorted(by_question[q_index])]))
    return out


def save_head(models: dict, inp: ExperimentInput, encoder_id: str, name: str) -> dict:
    """Saves the chosen head (git-ignored) and exports it to ONNX with a parity check."""
    import torch

    from .common import ARTIFACTS_DIR, sha256_file
    from .export_onnx import export_head

    folder = ARTIFACTS_DIR / name
    folder.mkdir(parents=True, exist_ok=True)
    state_path = folder / "head.pt"
    torch.save(models["chosen"].state_dict(), state_path)
    config = {"head": models["chosen_head"], "encoder_id": encoder_id, "slot_vocab": inp.slot_vocab, "n_slots": len(inp.slot_vocab),
              "embedding_dim": int(inp.vectors.shape[1]), "max_items": inp.max_items, "head_state_sha256": sha256_file(state_path)}
    write_json(folder / "head_config.json", config)
    onnx = export_head(models["chosen"], int(inp.vectors.shape[1]), len(inp.slot_vocab), folder / f"head_{models['chosen_head']}.onnx")
    return {"folder": f"ml/visual/artifacts/{name} (git-ignored)", "head_config": config, "onnx_head": onnx}


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--encoder", default="tinyclip-vit40m32-laion400m")
    parser.add_argument("--heads", default="set_pool,pairwise,set_transformer")
    parser.add_argument("--seeds", default=None, help="comma-separated; default from configs/visual.json")
    parser.add_argument("--threads", type=int, default=2)
    parser.add_argument("--out", default=str(REPORTS_DIR / "results" / "fashionstylist_text_proxy.json"))
    args = parser.parse_args(argv)
    cfg = visual_config()
    seed_everything(cfg["seed"], args.threads)
    started = time.time()

    setup = legacy_setup()
    baselines, baseline_info = legacy_baselines(setup)
    items_by_id, data = setup["items_by_id"], setup["data"]

    used = sorted({i for o in setup["splits"]["train"] + setup["splits"]["val"] + setup["splits"]["test"] for i in o["slots"].values()})
    folder = cache_dir() / "embeddings" / f"fashionstylist_text__{args.encoder}"
    cached = load_cache(folder, {"encoder_id": args.encoder, "modality": "text"})
    if cached is None or set(cached[1]) != set(used):
        encoder = load_encoder(args.encoder, args.threads)
        ids, vectors = embed_texts(encoder, used, [item_text(items_by_id[i]) for i in used])
        save_cache(folder, ids, vectors, {"encoder_id": args.encoder, "modality": "text", "text_fields": "title; raw_color; raw_style",
                                          "dataset": "fashionstylist_v1_en"})
        cached = load_cache(folder)
    vectors, row_of, _ = cached

    items = {i: Item(i, items_by_id[i]["category"], items_by_id[i]["subtype"]) for i in used}
    train_outfits = [Outfit(o["outfit_id"], tuple(o["slots"][k] for k in sorted(o["slots"]))) for o in setup["splits"]["train"]]
    forbidden = {frozenset(o["slots"].values()) for s in setup["splits"].values() for o in s}
    val_ex, val_q = to_sets(data["eval"]["val"])
    test_ex, test_q = to_sets(data["eval"]["test"])
    base = {}
    for name, pair in baselines.items():
        base[name] = {split: (np.asarray(pair[split][0], dtype=float), legacy_fitb_order(data["eval"][split], pair[split][1]))
                      for split in ("val", "test")}
    menswear = {o["outfit_id"] for o in setup["splits"]["test"] if o["subset"] == "Male"}
    womenswear = {o["outfit_id"] for o in setup["splits"]["test"] if o["subset"] == "Female"}
    inp = ExperimentInput(
        name="fashionstylist_text_proxy", items=items, vectors=vectors, row_of=row_of,
        slot_vocab=["tops", "bottoms", "dresses", "outerwear", "shoes"], train_outfits=train_outfits, forbidden=forbidden,
        val=EvalSet(val_ex, val_q), test=EvalSet(test_ex, test_q), baselines=base,
        test_subsets={"menswear (Male subset)": menswear, "womenswear (Female subset)": womenswear}, max_items=5,
        describe=lambda i: items_by_id[i]["title"],
        notes={"modality": "TEXT embeddings of item annotations (no images available for FashionStylist)",
               "encoder": args.encoder, "baselines": baseline_info,
               "splits": {k: len(v) for k, v in setup["splits"].items()},
               "test_negative_types": "legacy: random_all, one_swap, hard_style (same examples as ml/src)",
               "head_training_negatives": "this package: random_all, one_swap, one_swap_same_fine (fine = subtype), training split only"},
    )
    heads = tuple(h for h in args.heads.split(",") if h)
    seeds = [int(s) for s in args.seeds.split(",")] if args.seeds else None
    results, models = run_experiment(inp, cfg, heads=heads, seeds=seeds)
    results["seconds"] = round(time.time() - started, 1)
    results["artifacts"] = save_head(models, inp, args.encoder, "fashionstylist_text_proxy")
    write_json(args.out, results)
    print({k: v for k, v in results["test_headline"].items()})
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
