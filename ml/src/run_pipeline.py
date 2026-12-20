"""End-to-end, reproducible pipeline.

    python -m src.download_data      # once; verifies SHA-256 of pinned files
    python -m src.run_pipeline       # preprocess -> split -> train -> evaluate -> export

Model selection uses the validation split only. The test split is scored
once, after selection, for the final report. All randomness is seeded from
configs/pipeline.json.
"""

from __future__ import annotations

import math
import shutil
import subprocess
import sys
import time
from collections import Counter, defaultdict

import numpy as np

from . import export_model, reports
from .baselines import engine_port_parts, simple_rules_score
from .common import ML_ROOT, PROCESSED_DIR, REPORTS_DIR, pipeline_config, vocabulary_config, write_json
from .evaluation import OutfitBootstrap, auc, auc_with_ci, fitb_credit, fitb_with_ci, paired_difference, strip_samples
from .feature_engineering import feature_model, normalized_items
from .negatives import NEGATIVE_TYPES
from .preprocessing import preprocess
from .scorer import CompatibilityScorer
from .splitting import assign_splits, kfold_groups, leakage_audit, link_groups
from .training import FEATURE_SETS, BoostedTrees, StandardizedLogistic, prepare, to_matrix

MIN_GROUP_OUTFITS = 15
ENGINE_ORDER = ["tops", "bottoms", "dresses", "shoes", "outerwear"]


def single_season(seasons: list[str]) -> str:
    """Outfit season label(s) -> the one ClothingSeason the engine takes."""
    return seasons[-1] if seasons else "autumn"


def dart_round(x: float) -> int:
    return int(math.copysign(math.floor(abs(x) + 0.5), x))


# --------------------------------------------------------------------------- engine
def engine_pieces(slots, items_by_id, variant):
    pieces = []
    for category in ENGINE_ORDER:
        if category not in slots:
            continue
        item = items_by_id[slots[category]]
        if variant == "normalized":
            color = item["color"]
            style = "" if item["style"] == "unknown" else item["style"]
        else:
            color, style = item["raw_color"], item["raw_style"]
        pieces.append({"id": item["item_id"], "category": category, "color": color, "style": style, "season": "allSeasons"})
    return pieces


def run_dart_engine(cases: list[dict]) -> dict | None:
    dart = shutil.which("dart")
    if dart is None:
        return None
    cases_path = PROCESSED_DIR / "engine_cases.json"
    scores_path = PROCESSED_DIR / "engine_scores.json"
    write_json(cases_path, cases, indent=None)
    proc = subprocess.run(
        [dart, "run", "bin/engine_eval.dart", str(cases_path), str(scores_path)],
        cwd=ML_ROOT / "dart_reference", capture_output=True, text=True,
    )
    if proc.returncode != 0:
        print(proc.stdout, proc.stderr)
        raise SystemExit("Dart OutfitEngine harness failed")
    import json

    with open(scores_path, encoding="utf-8") as handle:
        return json.load(handle)


def run_dart_parity() -> dict:
    """Runs bin/parity_check.dart under the Dart VM (JIT) and as an AOT
    executable (the compilation mode Flutter release builds use)."""
    import json

    dart = shutil.which("dart")
    if dart is None:
        return {"status": "skipped: Dart SDK not found"}
    cwd = ML_ROOT / "dart_reference"
    results = {}
    if not (cwd / ".dart_tool" / "package_config.json").exists():
        subprocess.run([dart, "pub", "get", "--offline"], cwd=cwd, capture_output=True, text=True)
    runs = {"jit": [dart, "run", "bin/parity_check.dart", "--out", str(REPORTS_DIR / "dart_parity_jit.json")]}
    exe = cwd / "build" / "parity_check.exe"
    exe.parent.mkdir(exist_ok=True)
    compiled = subprocess.run([dart, "compile", "exe", "bin/parity_check.dart", "-o", str(exe)], cwd=cwd, capture_output=True, text=True)
    if compiled.returncode == 0:
        runs["aot"] = [str(exe), "--out", str(REPORTS_DIR / "dart_parity_aot.json")]
    for mode, command in runs.items():
        proc = subprocess.run(command, cwd=cwd, capture_output=True, text=True)
        if proc.returncode != 0:
            print(proc.stdout, proc.stderr)
            raise SystemExit(f"Dart parity check failed ({mode})")
        with open(REPORTS_DIR / f"dart_parity_{mode}.json", encoding="utf-8") as handle:
            results[mode] = json.load(handle)
    return results


def engine_scores_for(split_name, split, items_by_id, outfit_by_id, dart_scores, variant):
    """Returns (example_scores, fitb_scores, item_parts) using Dart scores
    when available (verified against the port) else the port."""
    out = {}
    for kind, rows in (("ex", split["examples"]), ("fitb", split["fitb_examples"])):
        totals, context_parts = [], []
        for index, example in enumerate(rows):
            outfit = outfit_by_id[example["outfit_id"]]
            pieces = engine_pieces(example["slots"], items_by_id, variant)
            parts = engine_port_parts(pieces, outfit["app_occasion"], single_season(outfit["seasons"]))
            key = f"{variant}:{split_name}:{kind}:{index}"
            if dart_scores is not None:
                if dart_scores[key] != parts["total"]:
                    raise SystemExit(f"Engine port disagrees with Dart OutfitEngine on {key}: {parts} vs {dart_scores[key]}")
                totals.append(dart_scores[key])
            else:
                totals.append(parts["total"])
            context_parts.append(parts["item"] + parts["outerwear"])
        out[kind] = (np.array(totals, dtype=float), np.array(context_parts, dtype=float))
    return out


def engine_cases(split_name, split, items_by_id, outfit_by_id, variant):
    cases = []
    for kind, rows in (("ex", split["examples"]), ("fitb", split["fitb_examples"])):
        for index, example in enumerate(rows):
            outfit = outfit_by_id[example["outfit_id"]]
            cases.append(
                {
                    "id": f"{variant}:{split_name}:{kind}:{index}",
                    "occasion": outfit["app_occasion"],
                    "season": single_season(outfit["seasons"]),
                    "items": engine_pieces(example["slots"], items_by_id, variant),
                }
            )
    return cases


# --------------------------------------------------------------------------- metrics
def fitb_credits(split, fitb_scores):
    by_question = defaultdict(list)
    for example, score in zip(split["fitb_examples"], fitb_scores):
        by_question[example["question"]].append((example["candidate"], score))
    credits = []
    for q_index in range(len(split["questions"])):
        scores = [s for _, s in sorted(by_question[q_index])]
        credits.append(fitb_credit(scores, 0))
    return np.array(credits)


def evaluate_scorer(split, ex_scores, fitb_scores, boot, outfit_by_id, subset_outfits=None):
    examples = split["examples"]
    labels = np.array([e["label"] for e in examples])
    row_outfits = [e["outfit_id"] for e in examples]
    credits = fitb_credits(split, fitb_scores)
    q_outfits = [q["outfit_id"] for q in split["questions"]]

    def restrict(keep_outfits):
        rows = [i for i, o in enumerate(row_outfits) if o in keep_outfits]
        qs = [i for i, o in enumerate(q_outfits) if o in keep_outfits]
        return rows, qs

    def block(rows, qs, local_boot):
        result = {"outfits": len({row_outfits[i] for i in rows})}
        if len(set(labels[rows])) == 2:
            result["auc"] = auc_with_ci(labels[rows], ex_scores[rows], [row_outfits[i] for i in rows], local_boot)
        if qs:
            result["fitb"] = fitb_with_ci(credits[qs], [q_outfits[i] for i in qs], local_boot)
        return result

    all_outfits = {o for o in row_outfits}
    rows, qs = restrict(all_outfits)
    result = block(rows, qs, boot)
    result["by_negative_type"] = {}
    for kind in NEGATIVE_TYPES:
        keep = [i for i, e in enumerate(examples) if e["type"] in ("positive", kind)]
        if len({examples[i]["type"] for i in keep}) == 2:
            result["by_negative_type"][kind] = {
                "negatives": sum(1 for i in keep if examples[i]["label"] == 0),
                "auc": auc_with_ci(labels[keep], ex_scores[keep], [row_outfits[i] for i in keep], boot),
            }
    result["by_fitb_slot"] = {}
    for slot in sorted({q["slot"] for q in split["questions"]}):
        q_keep = [i for i, q in enumerate(split["questions"]) if q["slot"] == slot]
        result["by_fitb_slot"][slot] = {"questions": len(q_keep), "fitb": float(np.mean(credits[q_keep]))}
    result["breakdowns"] = {}
    for field in ("gender_group", "season_raw", "occasion_raw", "app_occasion"):
        groups = defaultdict(set)
        for outfit_id in all_outfits:
            groups[outfit_by_id[outfit_id][field]].add(outfit_id)
        result["breakdowns"][field] = {}
        for value in sorted(groups, key=str):
            members = groups[value]
            if len(members) < MIN_GROUP_OUTFITS:
                result["breakdowns"][field][str(value)] = {"outfits": len(members), "insufficient": True}
                continue
            r, q = restrict(members)
            result["breakdowns"][field][str(value)] = block(r, q, boot)
    if subset_outfits is not None:
        r, q = restrict(set(subset_outfits))
        result["title_novel_subset"] = block(r, q, boot) if r else {"outfits": 0}
    return result


# --------------------------------------------------------------------------- main
def main() -> int:
    started = time.time()
    cfg = pipeline_config()
    vocab = vocabulary_config()
    seed = cfg["seed"]
    np.random.seed(seed)

    pre = preprocess(cfg["dataset"])
    items_by_id = {item["item_id"]: item for item in pre["items"]}
    usable = [o for o in pre["outfits"] if o["exclusion_reason"] is None and o["subset"] in cfg["training_subsets"]]
    outfit_by_id = {o["outfit_id"]: o for o in pre["outfits"]}

    split_of = assign_splits(usable, cfg["split_fractions"], seed)
    audit = leakage_audit(usable, split_of, items_by_id)
    if audit["item_ids_shared_between_splits"]:
        raise SystemExit("Leakage: item IDs shared across splits")
    splits = {name: [o for o in usable if split_of[o["outfit_id"]] == name] for name in ("train", "val", "test")}
    write_json(PROCESSED_DIR / "splits.json", {o: s for o, s in sorted(split_of.items())})
    print({k: len(v) for k, v in splits.items()})

    data = prepare(splits["train"], {"val": splits["val"], "test": splits["test"]}, items_by_id, vocab, cfg, seed)
    y_train = np.array([e["label"] for e in data["train_examples"]])
    val, test = data["eval"]["val"], data["eval"]["test"]
    full_scorer = CompatibilityScorer(feature_model(vocab, data["tables"]))

    # ---------------- engine scores (real Dart engine, verified against the port)
    cases = []
    for variant in ("normalized", "raw"):
        for split_name in ("val", "test"):
            cases += engine_cases(split_name, data["eval"][split_name], items_by_id, outfit_by_id, variant)
    dart_scores = run_dart_engine(cases)
    engine_source = "dart_outfit_engine" if dart_scores is not None else "python_port_unverified"
    engine = {
        (variant, split_name): engine_scores_for(split_name, data["eval"][split_name], items_by_id, outfit_by_id, dart_scores, variant)
        for variant in ("normalized", "raw")
        for split_name in ("val", "test")
    }
    print(f"engine scores from {engine_source}: {len(cases)} cases")

    # ---------------- model selection on validation
    def val_metrics(ex_scores, fitb_scores):
        labels = np.array([e["label"] for e in val["examples"]])
        return auc(labels, ex_scores), float(np.mean(fitb_credits(val, fitb_scores)))

    selection = []
    fitted = {}
    for set_name, names in FEATURE_SETS.items():
        x_train = to_matrix(data["train_rows"], names)
        x_val, x_val_fitb = to_matrix(val["rows"], names), to_matrix(val["fitb_rows"], names)
        for c in cfg["lr_c_grid"]:
            model = StandardizedLogistic(c).fit(x_train, y_train)
            v_auc, v_fitb = val_metrics(model.decision(x_val), model.decision(x_val_fitb))
            selection.append({"feature_set": set_name, "C": c, "val_auc": v_auc, "val_fitb": v_fitb, "n_features": len(names)})
            fitted[(set_name, c)] = model
    best_per_set = {}
    for row in selection:
        current = best_per_set.get(row["feature_set"])
        if current is None or (row["val_auc"], row["val_fitb"]) > (current["val_auc"], current["val_fitb"]):
            best_per_set[row["feature_set"]] = row
    chosen = max(best_per_set.values(), key=lambda r: (round(r["val_auc"], 3), r["val_fitb"], -r["n_features"]))
    chosen_names = FEATURE_SETS[chosen["feature_set"]]
    lr = fitted[(chosen["feature_set"], chosen["C"])]
    print("selected", chosen)

    x_train_sel = to_matrix(data["train_rows"], chosen_names)
    boosted = BoostedTrees(cfg["boosted_trees"], seed).fit(x_train_sel, y_train)
    b_auc, b_fitb = val_metrics(boosted.decision(to_matrix(val["rows"], chosen_names)), boosted.decision(to_matrix(val["fitb_rows"], chosen_names)))
    boosted_gain = b_auc - chosen["val_auc"]
    keep_boosted = boosted_gain >= cfg["boosted_keep_min_val_auc_gain"] and b_fitb >= chosen["val_fitb"]
    boosted_decision = {"val_auc": b_auc, "val_fitb": b_fitb, "val_auc_gain_over_lr": boosted_gain, "kept": keep_boosted}
    print("boosted", boosted_decision)

    # hybrid: engine context terms (season/occasion/outerwear) + ML points
    lr_val_ex = lr.decision(to_matrix(val["rows"], chosen_names))
    lr_val_fitb = lr.decision(to_matrix(val["fitb_rows"], chosen_names))
    eng_val = engine[("normalized", "val")]
    hybrid_selection = []
    for lam in cfg["hybrid_lambda_grid"]:
        h_ex = eng_val["ex"][1] + np.array([dart_round(lam * z) for z in lr_val_ex])
        h_fitb = eng_val["fitb"][1] + np.array([dart_round(lam * z) for z in lr_val_fitb])
        a, f = val_metrics(h_ex, h_fitb)
        hybrid_selection.append({"lambda": lam, "val_auc": a, "val_fitb": f})
    hybrid_lambda = max(hybrid_selection, key=lambda r: (round(r["val_auc"], 3), r["val_fitb"]))["lambda"]

    # label-shuffle sanity check and learning curve (validation only)
    rng = np.random.default_rng(seed)
    shuffled = StandardizedLogistic(chosen["C"]).fit(x_train_sel, rng.permutation(y_train))
    shuffle_auc = val_metrics(shuffled.decision(to_matrix(val["rows"], chosen_names)), shuffled.decision(to_matrix(val["fitb_rows"], chosen_names)))
    learning_curve = []
    train_ids = sorted({o["outfit_id"] for o in splits["train"]})
    fold_of = kfold_groups(train_ids, link_groups(splits["train"]), 4, seed)
    for quarters in (1, 2, 3, 4):
        keep = {o for o in train_ids if fold_of[o] < quarters}
        sub = prepare([o for o in splits["train"] if o["outfit_id"] in keep], {"val": splits["val"]}, items_by_id, vocab, cfg, seed, tag=f"lc{quarters}")
        y_sub = np.array([e["label"] for e in sub["train_examples"]])
        model = StandardizedLogistic(chosen["C"]).fit(to_matrix(sub["train_rows"], chosen_names), y_sub)
        sv = sub["eval"]["val"]
        a = auc([e["label"] for e in sv["examples"]], model.decision(to_matrix(sv["rows"], chosen_names)))
        f = float(np.mean(fitb_credits(sv, model.decision(to_matrix(sv["fitb_rows"], chosen_names)))))
        learning_curve.append({"train_outfits": len(keep), "val_auc": a, "val_fitb": f})

    # ---------------- final test evaluation (opened once, after all choices)
    boot = OutfitBootstrap([o["outfit_id"] for o in splits["test"]], cfg["bootstrap_resamples"], seed)
    novel = audit["title_novel_test_outfits"]
    eng_test = engine[("normalized", "test")]
    eng_raw_test = engine[("raw", "test")]
    test_lr_ex = lr.decision(to_matrix(test["rows"], chosen_names))
    test_lr_fitb = lr.decision(to_matrix(test["fitb_rows"], chosen_names))

    def norm_rows(rows_examples):
        return [normalized_items(e["slots"], items_by_id, vocab["scored_categories"]) for e in rows_examples]

    test_norm_ex, test_norm_fitb = norm_rows(test["examples"]), norm_rows(test["fitb_examples"])
    neutral = set(vocab["neutral_colors"])
    scorers = {
        "constant (naive)": (np.zeros(len(test["examples"])), np.zeros(len(test["fitb_examples"]))),
        "simple rules (category/colour/style)": (
            np.array([simple_rules_score(n, neutral) for n in test_norm_ex]),
            np.array([simple_rules_score(n, neutral) for n in test_norm_fitb]),
        ),
        "Wardrobe+ OutfitEngine (normalized inputs)": (eng_test["ex"][0], eng_test["fitb"][0]),
        "Wardrobe+ OutfitEngine (raw dataset strings)": (eng_raw_test["ex"][0], eng_raw_test["fitb"][0]),
        f"logistic regression [{chosen['feature_set']}] (selected)": (test_lr_ex, test_lr_fitb),
        "boosted trees (same features)": (
            boosted.decision(to_matrix(test["rows"], chosen_names)),
            boosted.decision(to_matrix(test["fitb_rows"], chosen_names)),
        ),
        f"hybrid: engine context + ML (lambda={hybrid_lambda})": (
            eng_test["ex"][1] + np.array([dart_round(hybrid_lambda * z) for z in test_lr_ex]),
            eng_test["fitb"][1] + np.array([dart_round(hybrid_lambda * z) for z in test_lr_fitb]),
        ),
    }
    for set_name, row in best_per_set.items():
        if set_name == chosen["feature_set"]:
            continue
        model = fitted[(set_name, row["C"])]
        names = FEATURE_SETS[set_name]
        scorers[f"logistic regression [{set_name}] (ablation)"] = (
            model.decision(to_matrix(test["rows"], names)),
            model.decision(to_matrix(test["fitb_rows"], names)),
        )
    # robustness: Wardrobe+ items often have no style; score with style removed
    def without_style(normalized_lists):
        rows = []
        for items in normalized_lists:
            stripped = [{**x, "style": "unknown"} for x in items]
            rows.append(full_scorer.compute_all_features(stripped))
        return to_matrix(rows, chosen_names)

    scorers["logistic regression (selected), style removed at test time"] = (
        lr.decision(without_style(test_norm_ex)),
        lr.decision(without_style(test_norm_fitb)),
    )

    results = {name: evaluate_scorer(test, ex, fb, boot, outfit_by_id, novel) for name, (ex, fb) in scorers.items()}
    lr_name = f"logistic regression [{chosen['feature_set']}] (selected)"
    engine_name = "Wardrobe+ OutfitEngine (normalized inputs)"
    hybrid_name = f"hybrid: engine context + ML (lambda={hybrid_lambda})"
    comparisons = {}
    for a_name, b_name in (
        (lr_name, engine_name),
        (lr_name, "simple rules (category/colour/style)"),
        (lr_name, "constant (naive)"),
        (hybrid_name, engine_name),
        ("boosted trees (same features)", lr_name),
    ):
        comparisons[f"{a_name} minus {b_name}"] = {
            "auc": paired_difference(results[a_name]["auc"], results[b_name]["auc"]),
            "fitb": paired_difference(results[a_name]["fitb"], results[b_name]["fitb"]),
        }

    # ---------------- grouped cross-validation over all usable outfits (stability)
    group_of = link_groups(usable)
    cv_fold = kfold_groups([o["outfit_id"] for o in usable], group_of, cfg["cv_folds"], seed + 1)
    cv_rows = []
    for fold in range(cfg["cv_folds"]):
        tr = [o for o in usable if cv_fold[o["outfit_id"]] != fold]
        te = [o for o in usable if cv_fold[o["outfit_id"]] == fold]
        d = prepare(tr, {"test": te}, items_by_id, vocab, cfg, seed, tag=f"cv{fold}")
        model = StandardizedLogistic(chosen["C"]).fit(to_matrix(d["train_rows"], chosen_names), np.array([e["label"] for e in d["train_examples"]]))
        t = d["eval"]["test"]
        labels = [e["label"] for e in t["examples"]]
        row = {"fold": fold, "train_outfits": len(tr), "test_outfits": len(te)}
        candidates = {
            "lr": (model.decision(to_matrix(t["rows"], chosen_names)), model.decision(to_matrix(t["fitb_rows"], chosen_names))),
            "engine_port": tuple(
                np.array([
                    engine_port_parts(engine_pieces(e["slots"], items_by_id, "normalized"), outfit_by_id[e["outfit_id"]]["app_occasion"],
                                      single_season(outfit_by_id[e["outfit_id"]]["seasons"]))["total"]
                    for e in rows_
                ], dtype=float)
                for rows_ in (t["examples"], t["fitb_examples"])
            ),
            "simple_rules": tuple(
                np.array([simple_rules_score(n, neutral) for n in norm_rows(rows_)]) for rows_ in (t["examples"], t["fitb_examples"])
            ),
        }
        for key, (ex, fb) in candidates.items():
            row[f"{key}_auc"] = auc(labels, ex)
            row[f"{key}_fitb"] = float(np.mean(fitb_credits(t, fb)))
        cv_rows.append(row)

    # ---------------- export + parity + latency
    model_meta = {
        "selected_feature_set": chosen["feature_set"],
        "C": chosen["C"],
        "train_outfits": len(splits["train"]),
        "train_outfits_by_gender": dict(Counter(o["gender_group"] for o in splits["train"])),
        "train_rows": int(len(y_train)),
        "train_negatives_by_type": dict(Counter(e["type"] for e in data["train_examples"] if e["label"] == 0)),
        "test_auc": results[lr_name]["auc"]["value"],
        "test_fitb": results[lr_name]["fitb"]["value"],
        "engine_test_auc": results[engine_name]["auc"]["value"],
        "engine_test_fitb": results[engine_name]["fitb"]["value"],
        "hybrid_lambda": hybrid_lambda,
        "seed": seed,
    }
    exported = export_model.export(vocab, data["tables"], chosen_names, lr.parameters(), cfg, pre["stats"], model_meta)
    # the exported JSON must reproduce the evaluated scores
    json_scorer = CompatibilityScorer(exported["model"])
    json_logits = np.array([json_scorer.score_normalized(n) for n in test_norm_ex])
    max_export_diff = float(np.max(np.abs(json_logits - test_lr_ex)))
    if max_export_diff > 1e-9:
        raise SystemExit(f"Exported model does not reproduce evaluated scores (max diff {max_export_diff})")
    latency = export_model.python_latency(json_scorer)
    dart_parity = run_dart_parity()

    metrics = {
        "engine_source": engine_source,
        "splits": {k: len(v) for k, v in splits.items()},
        "split_by_gender": {k: dict(Counter(o["gender_group"] for o in v)) for k, v in splits.items()},
        "leakage_audit": {k: (len(v) if isinstance(v, list) else v) for k, v in audit.items()},
        "examples": {
            "train": dict(Counter(e["type"] for e in data["train_examples"])),
            "val": dict(Counter(e["type"] for e in val["examples"])),
            "test": dict(Counter(e["type"] for e in test["examples"])),
            "val_fitb_questions": len(val["questions"]),
            "test_fitb_questions": len(test["questions"]),
        },
        "selection": selection,
        "selected": chosen,
        "boosted_trees": boosted_decision,
        "hybrid_selection": hybrid_selection,
        "hybrid_lambda": hybrid_lambda,
        "label_shuffle_sanity_val": {"auc": shuffle_auc[0], "fitb": shuffle_auc[1]},
        "learning_curve_val": learning_curve,
        "test_results": strip_samples(results),
        "paired_comparisons": strip_samples(comparisons),
        "grouped_cv": cv_rows,
        "export": {
            "model_bytes": exported["model_bytes"],
            "model_gzip_bytes": exported["model_gzip_bytes"],
            "parity_examples": exported["parity_count"],
            "max_abs_logit_diff_json_vs_training": max_export_diff,
        },
        "python_latency": latency,
        "dart_parity": dart_parity,
        "coefficients": dict(zip(chosen_names, lr.parameters()["coefficients"])),
        "runtime_seconds": round(time.time() - started, 1),
    }
    write_json(REPORTS_DIR / "metrics.json", metrics)
    reports.write_dataset_audit(pre, usable, splits, audit, cfg)
    reports.write_evaluation(metrics, cfg)
    print(f"done in {metrics['runtime_seconds']}s; test AUC {model_meta['test_auc']:.3f}, FITB {model_meta['test_fitb']:.3f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
