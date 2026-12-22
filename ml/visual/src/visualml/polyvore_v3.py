"""Smart Generate v3 experiment on real Polyvore images (disjoint variant).

    python -m visualml.polyvore_v3 prepare --features DIR --data DIR
    python -m visualml.polyvore_v3 search --stage 1|2|3|4
    python -m visualml.polyvore_v3 final

`prepare` builds garment identities, the clean split manifest, styling
segments, metadata ids, text embeddings and the fixed validation / test
examples. `search` trains configurations and records VALIDATION metrics only.
`final` trains the selected configuration with three seeds plus controls,
then scores the test split once.
"""

from __future__ import annotations

import argparse
import json
import time
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np
import torch

from .clean_splits import build_manifest, garment_groups, write_manifest
from .common import REPORTS_DIR, cache_dir, load_json, write_json
from .metadata_baseline import MetadataBaseline, color_from_text, load_color_phrases
from .polyvore import PolyvoreDataset
from .polyvore_tasks import APP_SLOT, project_app_shape
from .segments import SegmentLabeler, summarize
from .sets import Example, FitbQuestion
from .swaps import KINDS, SwapPools, build_eval, build_fitb_v3, item_info
from .train_v3 import (SLOTS, RunConfig, Store, eval_scores, score, selection_value, summary_metrics, train_run)

WORK = cache_dir() / "v3"
RESULTS = REPORTS_DIR / "results"
MANIFEST = REPORTS_DIR / "splits" / "polyvore_disjoint_clean_v1.json"
DEDUP = {"max_hamming": 4, "max_thumb_mae": 6.0, "min_cosine": 0.95}  # calibrated on a rendered sample (reports/data_cleaning_v3.md)
SEED = 2026


# ---------------------------------------------------------------------------- prepare
def item_text(meta: dict) -> str:
    return (meta.get("title") or meta.get("url_name") or "").strip()


def prepare(features: Path, data: Path, publish: bool = False, log=print) -> None:
    WORK.mkdir(parents=True, exist_ok=True)
    items = load_json(features / "items.json")
    vectors = np.load(features / "vectors.npy")
    color = np.load(features / "color.npy")
    thumbs = np.load(features / "thumbs.npy")
    dhash = np.load(features / "dhash.npy")
    ids, splits, sha = items["ids"], items["split"], items["sha256"]
    log(f"rows {len(ids)}, failed {len(items['failed'])}")
    groups, dedup_stats, dedup_examples = garment_groups(ids, sha, dhash, thumbs, vectors, DEDUP)
    log(dedup_stats)
    group_of_item = defaultdict(dict)
    for row, (item_id, split) in enumerate(zip(ids, splits)):
        group_of_item[split][item_id] = int(groups[row])

    ds = PolyvoreDataset.open(data, "disjoint")
    labeler = SegmentLabeler(ds.metadata, data / "categories.csv", ds.outfit_titles)
    outfits, segments, projection = {}, {}, {}
    for split in ("train", "valid", "test"):
        rows, reasons = [], Counter()
        for o in ds.outfits(split):
            projected, reason, _ = project_app_shape(ds, o.item_ids)
            if projected is None:
                reasons[reason] += 1
                continue
            if any(i not in group_of_item[split] for i in projected):
                reasons["image_missing"] += 1
                continue
            rows.append((o.set_id, list(projected)))
            segments[o.set_id] = labeler.outfit(o.set_id, projected, o.item_ids)
        outfits[split] = rows
        projection[split] = {"kept": len(rows), "excluded": dict(reasons)}
    write_json(WORK / "outfits_projected.json", {set_id: items for rows in outfits.values() for set_id, items in rows}, indent=None)
    manifest = build_manifest(outfits, group_of_item, segments)
    manifest["dedup_thresholds"] = DEDUP
    manifest["dedup_stats"] = dedup_stats
    manifest["projection"] = projection
    manifest["segments"] = {s: summarize({o: segments[o] for o in manifest["splits"][s]}) for s in manifest["splits"]}
    manifest["seen_garment_test_segments"] = summarize({o: segments[o] for o in manifest["seen_garment_test"]})
    write_manifest(WORK / "manifest.json", manifest)
    if publish:
        write_manifest(MANIFEST, manifest)
    write_json(WORK / "dedup_examples.json", dedup_examples)
    write_json(WORK / "segments.json", segments)

    # one feature row per item id (identical features across splits)
    first = {}
    for row, item_id in enumerate(ids):
        first.setdefault(item_id, row)
    uniq = sorted(first)
    rows = np.array([first[i] for i in uniq])
    group_of = {i: int(groups[first[i]]) for i in uniq}
    np.save(WORK / "emb_image.npy", vectors[rows])
    np.save(WORK / "color.npy", color[rows])
    phrases = load_color_phrases()
    texts = {i: item_text(ds.metadata.get(i, {})) for i in uniq}
    cwords = {i: color_from_text(f"{ds.metadata.get(i, {}).get('title') or ''} {ds.metadata.get(i, {}).get('url_name') or ''}", phrases) for i in uniq}
    train_items = {i for _, its in outfits["train"] for i in its}
    fine_vocab = sorted({str(ds.metadata[i]["category_id"]) for i in train_items})
    cword_vocab = sorted({cwords[i] for i in train_items} - {"unknown"})
    meta = {"ids": uniq, "group": [group_of[i] for i in uniq],
            "slot": [APP_SLOT[ds.semantic(i)] for i in uniq], "fine": [str(ds.metadata[i]["category_id"]) for i in uniq],
            "fine_name": [ds.fine(i) for i in uniq], "cword": [cwords[i] for i in uniq], "text": [texts[i] for i in uniq],
            "fine_vocab": fine_vocab, "cword_vocab": cword_vocab}
    write_json(WORK / "items_meta.json", meta, indent=None)
    log("prepared; manifest digest written")


def text_embeddings(log=print) -> None:
    from .encoders import load_encoder

    meta = load_json(WORK / "items_meta.json")
    encoder = load_encoder("tinyclip-vit40m32-laion400m", threads=2)
    texts = [t if t else f"a {f}" for t, f in zip(meta["text"], meta["fine_name"])]
    started = time.time()
    emb = encoder.encode_text(texts, batch_size=256)
    np.save(WORK / "emb_text.npy", emb.astype(np.float32))
    log(f"text embeddings {emb.shape} in {time.time() - started:.0f}s")


# ---------------------------------------------------------------------------- shared state
class Context:
    def __init__(self, embeddings: str = "image"):
        manifest = load_json(WORK / "manifest.json")
        meta = load_json(WORK / "items_meta.json")
        self.manifest, self.meta = manifest, meta
        self.segments = load_json(WORK / "segments.json")
        projected = load_json(WORK / "outfits_projected.json")
        self.ids = meta["ids"]
        color = np.load(WORK / "color.npy")
        fine_index = {f: k + 1 for k, f in enumerate(meta["fine_vocab"])}
        cword_index = {c: k + 1 for k, c in enumerate(meta["cword_vocab"])}
        slot_index = {s: k + 1 for k, s in enumerate(SLOTS)}
        emb = np.load(WORK / ("emb_image.npy" if embeddings == "image" else "emb_text.npy"))
        info_rows = {i: k for k, i in enumerate(self.ids)}
        self.row = info_rows
        slot_of = dict(zip(self.ids, meta["slot"]))
        self.outfits = {split: [(o, projected[o]) for o in set_ids] for split, set_ids in manifest["splits"].items()}
        self.seen_test = [(o, projected[o]) for o in manifest["seen_garment_test"]]
        train_ids = {i for _, its in self.outfits["train"] for i in its}
        train_rows = np.array([info_rows[i] for i in sorted(train_ids)])
        self.store = Store(self.ids, emb.astype(np.float32), color.astype(np.float32), color[train_rows].mean(0),
                           color[train_rows].std(0) + 1e-6, np.array([fine_index.get(f, 0) for f in meta["fine"]]),
                           np.array([cword_index.get(c, 0) for c in meta["cword"]]),
                           np.array([slot_index[s] for s in meta["slot"]]), len(fine_index), len(cword_index))
        info = item_info(self.ids, slot_of, dict(zip(self.ids, meta["fine"])), dict(zip(self.ids, meta["group"])),
                         {i: color[k] for k, i in enumerate(self.ids)}, dict(zip(self.ids, meta["text"])))
        self.info = info
        self.pools = {s: SwapPools.build(info, self.outfits[s]) for s in ("train", "valid", "test")}
        self.pools["seen_test"] = SwapPools.build(info, self.seen_test + self.outfits["test"])
        self.forbidden = {frozenset(its) for s in self.outfits.values() for _, its in s} | {frozenset(its) for _, its in self.seen_test}
        self.group_of = {}
        for set_id, seg in self.segments.items():
            self.group_of[set_id] = {"menswear": "men_mixed", "mixed": "men_mixed", "neutral": "neutral"}.get(seg["segment"], "womenswear")
        self.evalsets = {s: self._evalset(s, k) for k, s in enumerate(("valid", "test"))}
        self.evalsets["seen_test"] = self._evalset_from(self.seen_test, self.pools["seen_test"], 7)

    def _evalset(self, split, k):
        return self._evalset_from(self.outfits[split], self.pools[split], k)

    def _evalset_from(self, outfits, pools, k):
        examples = build_eval(outfits, pools, KINDS, SEED + 100 + k, self.forbidden)
        fitb = {mode: build_fitb_v3(outfits, pools, mode, SEED + 200 + 10 * k + j) for j, mode in enumerate(("slot", "fine", "color"))}
        return examples, fitb

    def minority(self, split) -> set:
        return {o for o, _ in self.outfits[split] if self.segments[o]["segment"] != "womenswear"}

    def segment_ids(self, split, segment) -> set:
        return {o for o, _ in self.outfits[split] if self.segments[o]["segment"] == segment}


# ---------------------------------------------------------------------------- validation
def make_val_eval(ctx: Context):
    examples, fitb = ctx.evalsets["valid"]
    minority = ctx.minority("valid")

    def val_eval(model, zero=False):
        scorer = lambda tuples: score(model, ctx.store, tuples, zero=zero)
        ex, fb = eval_scores(scorer, examples, fitb)
        overall = summary_metrics(examples, ex, fitb, fb)
        mino = summary_metrics(examples, ex, fitb, fb, minority)
        value = selection_value(overall, mino)
        keep = ("fitb_slot", "fitb_fine", "fitb_color", "auc_all", "auc_same_fine", "auc_color_changed", "auc_type_swap")
        return value, {**{k: round(overall[k], 4) for k in keep}, "minority_fitb_slot": round(mino["fitb_slot"], 4)}

    return val_eval


STAGES = {
    1: [dict(head=h, use_color=c, use_meta=m) for h in ("set_pool", "pairwise") for c in (False, True) for m in (False, True)],
    2: "loss", 3: "sampling", 4: "negatives",
}


def run_configs(ctx: Context, configs: list[RunConfig], tag: str, log=print) -> list[dict]:
    val_eval = make_val_eval(ctx)
    out = []
    for cfg in configs:
        model, info = train_run(cfg, ctx.store, ctx.outfits["train"], ctx.pools["train"], ctx.forbidden, ctx.group_of, val_eval, log)
        value, metrics = val_eval(model)
        row = {"stage": tag, "config": cfg.__dict__ | {"name": cfg.name()}, "val_selection": value, "val": metrics,
               "best_epoch": info["best_epoch"], "seconds": info["seconds"], "parameters": info["parameters"]}
        out.append(row)
        with open(RESULTS / "polyvore_v3_search.jsonl", "a", encoding="utf-8") as handle:
            handle.write(json.dumps(row) + "\n")
        torch.save(model.state_dict(), WORK / f"model_{model_key(cfg)}.pt")
    return out


def model_key(cfg: RunConfig) -> str:
    import hashlib

    return hashlib.sha256(cfg.name().encode()).hexdigest()[:12]


def best_so_far(stage_rows: list[dict], tolerance: float = 0.003) -> dict:
    """Highest validation selection value; within `tolerance` the simpler config wins
    (set_pool before pairwise, fewer feature groups)."""
    top = max(r["val_selection"] for r in stage_rows)
    eligible = [r for r in stage_rows if r["val_selection"] >= top - tolerance]

    def complexity(r):
        c = r["config"]
        return (c["head"] == "pairwise", int(c["use_color"]) + int(c["use_meta"]), -r["val_selection"])

    return min(eligible, key=complexity)


def load_search() -> list[dict]:
    path = RESULTS / "polyvore_v3_search.jsonl"
    return [json.loads(line) for line in open(path, encoding="utf-8")] if path.exists() else []


def search(stage: int, log=print) -> None:
    ctx = Context("image")
    rows = load_search()
    if stage == 1:
        configs = [RunConfig(**c) for c in STAGES[1]]
    else:
        base = best_so_far([r for r in rows if r["stage"] in {f"stage{s}" for s in range(1, stage)}])["config"]
        base = {k: v for k, v in base.items() if k != "name"}
        log(f"stage {stage} starts from {base}")
        if stage == 2:
            configs = [RunConfig(**(base | {"loss": loss})) for loss in ("bce", "rank", "listwise") if loss != base["loss"]]
        elif stage == 3:
            configs = [RunConfig(**(base | {"sampling": s})) for s in ("balanced", "moderate") if s != base["sampling"]]
        elif stage == 4:
            mixes = [{"random_all": 1, "one_swap": 2, "same_fine": 1},
                     {"random_all": 1, "one_swap": 1, "same_fine": 1, "color_changed": 1, "type_swap": 1, "formality_swap": 1}]
            configs = [RunConfig(**(base | {"train_mix": m})) for m in mixes if m != base["train_mix"]]
        else:
            raise ValueError(stage)
    run_configs(ctx, configs, f"stage{stage}", log)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("prepare")
    p.add_argument("--features", required=True)
    p.add_argument("--data", required=True)
    p.add_argument("--publish", action="store_true", help="also write the manifest to reports/splits (real data only)")
    sub.add_parser("text")
    s = sub.add_parser("search")
    s.add_argument("--stage", type=int, required=True)
    args = parser.parse_args(argv)
    torch.set_num_threads(2)
    if args.command == "prepare":
        WORK.mkdir(parents=True, exist_ok=True)
        write_json(WORK / "paths.json", {"data": str(Path(args.data).resolve()), "features": str(Path(args.features).resolve())})
        prepare(Path(args.features), Path(args.data), args.publish)
    elif args.command == "text":
        text_embeddings()
    elif args.command == "search":
        search(args.stage)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
