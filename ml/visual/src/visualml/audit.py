"""Polyvore dataset audit (runs where the data is available).

    python -m visualml.audit [--data DIR] [--variant disjoint] [--images] [--sample 24]

Without --images it audits splits, outfits, garments, metadata, categories,
duplicates by item set, cross-split leakage by item id, the app-shape
projection and keyword-based gender / occasion / season coverage. With
--images it also decodes every image: missing and corrupt files, sizes,
white-background share, exact duplicates (SHA-256 of the bytes) and
near-duplicates (64-bit difference hash) within and across splits, and writes
a deterministic contact sheet of sample outfits to cache/audit/ (never
committed: the photographs belong to third parties).
"""

from __future__ import annotations

import argparse
import hashlib
from collections import Counter, defaultdict

import numpy as np
from PIL import Image, ImageDraw

from .common import REPORTS_DIR, cache_dir, data_dir, relpath, write_json
from .images import ImageDecodeError, image_stats, load_image, pad_to_square
from .polyvore import SPLITS, PolyvoreDataset, split_summary
from .polyvore_tasks import (app_shape_outfits, gender_signal, occasion_season_signal, project_app_shape, stable_order)


def dhash(image: Image.Image) -> int:
    small = np.asarray(image.convert("L").resize((9, 8), Image.Resampling.BILINEAR), dtype=np.int16)
    bits = (small[:, 1:] > small[:, :-1]).flatten()
    return int("".join("1" if b else "0" for b in bits), 2)


def metadata_coverage(ds: PolyvoreDataset, item_ids) -> dict:
    fields = ("title", "description", "url_name", "categories", "category_id", "semantic_category", "related")
    counts = Counter()
    for i in item_ids:
        meta = ds.metadata.get(i)
        if meta is None:
            counts["no_metadata_record"] += 1
            continue
        for f in fields:
            if meta.get(f) not in (None, "", []):
                counts[f] += 1
    n = len(item_ids)
    return {f: round(counts[f] / n, 4) if n else None for f in fields + ("no_metadata_record",)}


def structural_audit(ds: PolyvoreDataset) -> dict:
    out = {"variant": ds.variant, "splits": {}, "metadata_records": len(ds.metadata), "categories_csv_rows": len(ds.categories)}
    items_by_split, sets_by_split, keys_by_split = {}, {}, {}
    for split in SPLITS:
        outfits = ds.outfits(split)
        summary = split_summary(ds, split)
        compat = ds.compatibility(split)
        fitb = ds.fitb(split)
        summary["compatibility_questions"] = {"total": len(compat), "positive": sum(q.label for q in compat)}
        summary["fitb_questions"] = len(fitb)
        keys = Counter(frozenset(o.item_ids) for o in outfits)
        summary["duplicate_outfits_same_item_set"] = sum(v - 1 for v in keys.values() if v > 1)
        items = {i for o in outfits for i in o.item_ids}
        summary["metadata_coverage"] = metadata_coverage(ds, items)
        summary["semantic_category_counts"] = dict(Counter(ds.semantic(i) for o in outfits for i in o.item_ids).most_common())
        summary["distinct_fine_categories"] = len({ds.fine(i) for i in items})
        _, projection = app_shape_outfits(ds, split)
        kept = sum(1 for o in outfits if project_app_shape(ds, o.item_ids)[0] is not None)
        summary["app_shape_projection"] = {"kept": kept, "share": round(kept / len(outfits), 4) if outfits else None, **projection}
        signals = [gender_signal(ds, o.set_id, o.item_ids) for o in outfits]
        summary["gender_keyword_signal"] = {k: sum(s[k] for s in signals) for k in signals[0]} if signals else {}
        occ = [occasion_season_signal(ds, o.set_id, o.item_ids) for o in outfits]
        summary["occasion_season_keyword_signal"] = {k: sum(s[k] for s in occ) for k in occ[0]} if occ else {}
        out["splits"][split] = summary
        items_by_split[split], sets_by_split[split], keys_by_split[split] = items, {o.set_id for o in outfits}, set(keys)
    overlap = {}
    for a in SPLITS:
        for b in SPLITS:
            if a < b:
                overlap[f"{a}&{b}"] = {"item_ids": len(items_by_split[a] & items_by_split[b]),
                                       "set_ids": len(sets_by_split[a] & sets_by_split[b]),
                                       "identical_item_sets": len(keys_by_split[a] & keys_by_split[b])}
    out["cross_split_overlap"] = overlap
    return out


def image_audit(ds: PolyvoreDataset, max_images_per_split: int | None = None) -> dict:
    out = {"splits": {}}
    sha_by_split, dh_by_split = defaultdict(dict), defaultdict(dict)
    for split in SPLITS:
        wanted = {i for o in ds.outfits(split) for i in o.item_ids}
        if max_images_per_split:
            wanted = set(stable_order(wanted)[:max_images_per_split])
        store = ds.image_store(split)
        stats, failures, seen = [], Counter(), set()
        for item_id, data in store.iter_images(wanted):
            seen.add(item_id)
            if not data:
                failures["empty"] += 1
                continue
            try:
                image = load_image(data)
            except ImageDecodeError:
                failures["decode_error"] += 1
                continue
            stats.append(image_stats(image))
            sha_by_split[split][item_id] = hashlib.sha256(data).hexdigest()
            dh_by_split[split][item_id] = dhash(image)
        widths = np.array([s["width"] for s in stats]) if stats else np.zeros(0)
        heights = np.array([s["height"] for s in stats]) if stats else np.zeros(0)
        white = np.array([s["white_border_fraction"] for s in stats]) if stats else np.zeros(0)
        flat = np.array([s["std_brightness"] for s in stats]) if stats else np.zeros(0)
        sha_counts = Counter(sha_by_split[split].values())
        dh_counts = Counter(dh_by_split[split].values())
        out["splits"][split] = {
            "store": {k: v for k, v in store.describe().items() if k != "schema"},
            "items_expected": len(wanted), "items_found": len(seen), "missing": len(wanted - seen),
            "failures": dict(failures), "decoded": len(stats),
            "width_median": float(np.median(widths)) if len(widths) else None,
            "height_median": float(np.median(heights)) if len(heights) else None,
            "smaller_than_150px": int(((widths < 150) | (heights < 150)).sum()) if len(widths) else 0,
            "white_border_share_ge_0_9": round(float((white >= 0.9).mean()), 4) if len(white) else None,
            "near_uniform_images": int((flat < 3).sum()) if len(flat) else 0,
            "exact_duplicate_images_within_split": sum(v - 1 for v in sha_counts.values() if v > 1),
            "dhash_collisions_within_split": sum(v - 1 for v in dh_counts.values() if v > 1),
        }
    cross = {}
    for a in SPLITS:
        for b in SPLITS:
            if a < b:
                cross[f"{a}&{b}"] = {"identical_image_bytes": len(set(sha_by_split[a].values()) & set(sha_by_split[b].values())),
                                     "identical_dhash": len(set(dh_by_split[a].values()) & set(dh_by_split[b].values()))}
    out["cross_split_image_overlap"] = cross
    out["schema"] = ds.image_store("train").describe().get("schema")
    return out


def contact_sheet(ds: PolyvoreDataset, split: str, n_outfits: int, path) -> str:
    outfits = {o.set_id: o for o in ds.outfits(split)}
    chosen = [outfits[s] for s in stable_order(outfits)[:n_outfits]]
    wanted = {i for o in chosen for i in o.item_ids}
    images = {}
    for item_id, data in ds.image_store(split).iter_images(wanted):
        try:
            images[item_id] = pad_to_square(load_image(data)).resize((112, 112))
        except ImageDecodeError:
            pass
    width = max(len(o.item_ids) for o in chosen) * 116 + 4
    sheet = Image.new("RGB", (width, len(chosen) * 132 + 4), "white")
    draw = ImageDraw.Draw(sheet)
    for row, outfit in enumerate(chosen):
        y = 4 + row * 132
        draw.text((4, y), f"{outfit.set_id}", fill="black")
        for col, item_id in enumerate(outfit.item_ids):
            if item_id in images:
                sheet.paste(images[item_id], (4 + col * 116, y + 14))
            else:
                draw.rectangle((4 + col * 116, y + 14, 116 + col * 116, y + 126), outline="red")
            draw.text((4 + col * 116, y + 116), ds.semantic(item_id)[:16], fill="gray")
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path)
    return relpath(path)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Polyvore dataset audit")
    parser.add_argument("--data", default=str(data_dir() / "polyvore"))
    parser.add_argument("--variant", default="disjoint", choices=["disjoint", "nondisjoint"])
    parser.add_argument("--images", action="store_true")
    parser.add_argument("--max-images-per-split", type=int, default=None)
    parser.add_argument("--sample", type=int, default=24)
    parser.add_argument("--out", default=None)
    args = parser.parse_args(argv)
    ds = PolyvoreDataset.open(args.data, args.variant)
    report = {"structure": structural_audit(ds)}
    if args.images:
        report["images"] = image_audit(ds, args.max_images_per_split)
        report["contact_sheet"] = contact_sheet(ds, "test", args.sample, cache_dir() / "audit" / f"polyvore_{args.variant}_test_sample.png")
    out = args.out or REPORTS_DIR / "results" / f"polyvore_audit_{args.variant}.json"
    write_json(out, report)
    print(f"wrote {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
