"""End-to-end visual experiment on Polyvore Outfits (needs the data locally).

Steps: open the dataset -> build app-shape and/or official tasks -> embed every
needed item image once (cached) -> metadata baseline -> heads + controls ->
test metrics on the same examples -> results JSON.

Example (after `python -m visualml.hf_access download --part disjoint_questions
--part metadata --part disjoint_images --yes`):

    python -m visualml.polyvore_experiment --task app_shape \
        --max-train-outfits 3000 --max-eval-outfits 1000      # small first run
    python -m visualml.polyvore_experiment --task both          # full disjoint split

The script prints an image count and a time estimate before embedding and
stops unless --yes is given when the estimate exceeds --confirm-minutes.
"""

from __future__ import annotations

import argparse
import time

import numpy as np

from .common import REPORTS_DIR, cache_dir, data_dir, seed_everything, visual_config, write_json
from .embed import embed_image_stream, load_cache, preprocess_id, save_cache
from .encoders import load_encoder
from .experiment import EvalSet, ExperimentInput, run_experiment
from .metadata_baseline import MetadataBaseline, color_from_text, load_color_phrases
from .polyvore import PolyvoreDataset
from .polyvore_tasks import (APP_SLOTS, SEMANTIC, app_shape_outfits, gender_signal, make_items, official_outfits,
                             official_questions)
from .sets import Pools, build_examples, build_fitb, fitb_as_examples
from .evaluate import split_fitb_scores


def ensure_embeddings(ds: PolyvoreDataset, needed_by_split: dict[str, set], encoder_id: str, mode: str, threads: int,
                      yes: bool, confirm_minutes: float, log=print):
    folder = cache_dir() / "embeddings" / f"polyvore_{ds.variant}__{encoder_id}__{preprocess_id(mode)}"
    cached = load_cache(folder, {"encoder_id": encoder_id, "preprocess_id": preprocess_id(mode)})
    have_vectors, have_ids, failures = [], [], {}
    if cached is not None:
        vectors, row_of, manifest = cached
        failures = manifest.get("failures", {})
        have_ids = sorted(row_of, key=row_of.get)
        have_vectors = [vectors]
    have = set(have_ids) | set(failures)
    missing = {split: ids - have for split, ids in needed_by_split.items()}
    total_missing = sum(len(v) for v in missing.values())
    if total_missing:
        encoder = load_encoder(encoder_id, threads)
        probe = np.zeros((16, 224, 224, 3), dtype=np.uint8)
        encoder.encode_uint8(probe)
        started = time.perf_counter()
        encoder.encode_uint8(probe)
        per_image = (time.perf_counter() - started) / 16 + 0.004  # + decode/resize
        minutes = total_missing * per_image / 60
        log(f"{total_missing} images to embed with {encoder_id}: about {minutes:.0f} min on this machine")
        if minutes > confirm_minutes and not yes:
            raise SystemExit("Stopping before a long embedding job. Re-run with --yes, or limit --max-*-outfits.")
        for split, wanted in missing.items():
            if not wanted:
                continue
            store = ds.image_store(split)
            log(f"embedding {len(wanted)} {split} images from {store.describe().get('layout')}")
            ids, vectors, fails = embed_image_stream(encoder, store.iter_images(wanted), mode)
            not_found = wanted - set(ids) - set(fails)
            fails.update({i: "no image for this item id in the image store" for i in not_found})
            have_ids += ids
            have_vectors.append(vectors)
            failures.update(fails)
        matrix = np.concatenate([v for v in have_vectors if len(v)]) if have_vectors else np.zeros((0, encoder.embed_dim))
        save_cache(folder, have_ids, matrix, {"encoder_id": encoder_id, "preprocess_id": preprocess_id(mode),
                                              "dataset": f"polyvore_{ds.variant}", "failures": failures})
        cached = load_cache(folder)
    vectors, row_of, manifest = cached
    return vectors, row_of, manifest.get("failures", {})


def attributes_for(ds: PolyvoreDataset, item_ids) -> dict:
    phrases = load_color_phrases()
    return {i: {"fine": ds.fine(i), "color": color_from_text(ds.text(i), phrases)} for i in item_ids}


def baseline_scores(model, evalset_examples, questions):
    ex = model([e.items for e in evalset_examples])
    flat = model([e.items for e in fitb_as_examples(questions)]) if questions else np.zeros(0)
    return np.asarray(ex, dtype=float), split_fitb_scores(questions, flat)


def build_app_shape(ds, args, cfg, log):
    limits = {"train": args.max_train_outfits, "valid": args.max_eval_outfits, "test": args.max_eval_outfits}
    outfits, projection = {}, {}
    for split in ("train", "valid", "test"):
        outfits[split], projection[split] = app_shape_outfits(ds, split, limits[split])
        log(f"app-shape {split}: {len(outfits[split])} outfits ({projection[split]['excluded']})")
    return outfits, projection


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Polyvore visual compatibility experiment")
    parser.add_argument("--data", default=str(data_dir() / "polyvore"))
    parser.add_argument("--variant", default="disjoint", choices=["disjoint", "nondisjoint"])
    parser.add_argument("--task", default="app_shape", choices=["app_shape", "official", "both"])
    parser.add_argument("--encoder", default="tinyclip-vit40m32-laion400m")
    parser.add_argument("--preprocess", default="pad", choices=["pad", "crop"])
    parser.add_argument("--max-train-outfits", type=int, default=None)
    parser.add_argument("--max-eval-outfits", type=int, default=None)
    parser.add_argument("--heads", default="set_pool,pairwise,set_transformer")
    parser.add_argument("--seeds", default=None)
    parser.add_argument("--threads", type=int, default=2)
    parser.add_argument("--yes", action="store_true")
    parser.add_argument("--confirm-minutes", type=float, default=30.0)
    parser.add_argument("--out-dir", default=str(REPORTS_DIR / "results"))
    args = parser.parse_args(argv)
    cfg = visual_config()
    seed = cfg["seed"]
    seed_everything(seed, args.threads)
    ds = PolyvoreDataset.open(args.data, args.variant)
    heads = tuple(h for h in args.heads.split(",") if h)
    seeds = [int(s) for s in args.seeds.split(",")] if args.seeds else None
    neg = cfg["negatives"]
    eval_counts = {k: neg["eval_per_type"] for k in neg["eval_types"]}
    tasks = ["app_shape", "official"] if args.task == "both" else [args.task]

    plans = {}
    if "app_shape" in tasks:
        plans["app_shape"] = build_app_shape(ds, args, cfg, print)
    if "official" in tasks:
        limits = {"train": args.max_train_outfits, "valid": args.max_eval_outfits, "test": args.max_eval_outfits}
        plans["official"] = ({s: official_outfits(ds, s, limits[s]) for s in ("train", "valid", "test")}, {})
    needed = {s: set() for s in ("train", "valid", "test")}
    official_q = {}
    for task, (outfits, _) in plans.items():
        for split, rows in outfits.items():
            for o in rows:
                needed[split].update(o.items)
        if task == "official":
            for split in ("valid", "test"):
                keep = {o.outfit_id for o in outfits[split]}
                official_q[split] = official_questions(ds, split, keep)
                for e in official_q[split][0]:
                    needed[split].update(e.items)
                for q in official_q[split][1]:
                    needed[split].update(q.context + q.candidates)
    vectors, row_of, failures = ensure_embeddings(ds, needed, args.encoder, args.preprocess, args.threads, args.yes,
                                                  args.confirm_minutes)
    ok = set(row_of)

    for task, (outfits, projection) in plans.items():
        started = time.time()
        clean = {s: [o for o in rows if set(o.items) <= ok] for s, rows in outfits.items()}
        dropped = {s: len(outfits[s]) - len(clean[s]) for s in clean}
        all_ids = {i for rows in clean.values() for o in rows for i in o.items}
        if task == "official":
            for split in ("valid", "test"):
                ex, qs = official_q[split]
                official_q[split] = ([e for e in ex if set(e.items) <= ok], [q for q in qs if set(q.context + q.candidates) <= ok])
                all_ids |= {i for e in official_q[split][0] for i in e.items}
                all_ids |= {i for q in official_q[split][1] for i in q.context + q.candidates}
        items = make_items(ds, all_ids, task)
        forbidden = {frozenset(o.items) for rows in clean.values() for o in rows}
        if task == "app_shape":
            evalsets = {}
            for k, split in enumerate(("valid", "test")):
                pools = Pools(items, clean[split])
                evalsets[split] = EvalSet(build_examples(clean[split], pools, eval_counts, seed + 11 + k, neg["max_attempts"], forbidden),
                                          build_fitb(clean[split], pools, neg["fitb_distractors"], seed + 21 + k, neg["max_attempts"]))
            slot_vocab, max_items = APP_SLOTS, 4
        else:
            evalsets = {s: EvalSet(*official_q[s]) for s in ("valid", "test")}
            slot_vocab = SEMANTIC
            max_items = max(len(e.items) for s in ("train", "valid", "test")
                            for e in (clean[s] if s == "train" else evalsets[s].examples))
        train_pools = Pools(items, clean["train"])
        train_examples = build_examples(clean["train"], train_pools, neg["train_mix"], seed, neg["max_attempts"], forbidden)
        meta = MetadataBaseline(attributes_for(ds, all_ids)).fit({o.outfit_id: o.items for o in clean["train"]}, train_examples,
                                                                  evalsets["valid"].examples)
        baselines = {"metadata_pmi_lr": {"val": baseline_scores(meta, evalsets["valid"].examples, evalsets["valid"].questions),
                                         "test": baseline_scores(meta, evalsets["test"].examples, evalsets["test"].questions)}}
        menswear = {o.outfit_id for o in clean["test"] if gender_signal(ds, o.outfit_id, o.items)["likely_menswear"]}
        inp = ExperimentInput(
            name=f"polyvore_{args.variant}_{task}", items=items, vectors=vectors, row_of=row_of, slot_vocab=slot_vocab,
            train_outfits=clean["train"], forbidden=forbidden, val=evalsets["valid"], test=evalsets["test"],
            baselines=baselines, test_subsets={"likely menswear (keyword heuristic)": menswear} if task == "app_shape" else {},
            max_items=max_items, describe=lambda i: (ds.metadata.get(i, {}).get("title") or ds.fine(i))[:80],
            notes={"modality": "IMAGE embeddings", "encoder": args.encoder, "preprocess": preprocess_id(args.preprocess),
                   "variant": args.variant, "task": task, "projection": projection,
                   "outfits_dropped_for_missing_images": dropped, "image_failures": len(failures),
                   "limits": {"train": args.max_train_outfits, "eval": args.max_eval_outfits},
                   "metadata_baseline": f"PMI pair tables on fine category and title colour + logistic regression (C={meta.C})"})
        results, _ = run_experiment(inp, cfg, heads=heads, seeds=seeds)
        results["seconds"] = round(time.time() - started, 1)
        write_json(f"{args.out_dir}/polyvore_{args.variant}_{task}.json", results)
        print(task, results["test_headline"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
