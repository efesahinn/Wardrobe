"""Raw FashionStylist CSVs -> normalized items and Wardrobe+-shaped outfits.

Outputs (git-ignored, under ml/data/processed/):
  items.jsonl    one row per source item, with normalized attributes
  outfits.jsonl  one row per source outfit, with the app projection and
                 an exclusion reason when it cannot be used
  preprocess_stats.json  numbers used by reports/dataset_audit.md

Usage (from ml/):  python -m src.preprocessing
"""

from __future__ import annotations

import csv
import re
import sys
from collections import Counter

from .common import PROCESSED_DIR, RAW_DIR, datasets_config, pipeline_config, vocabulary_config, write_json, write_jsonl
from .normalization import UNKNOWN, Normalizer, normalize_text

# FashionStylist category -> Wardrobe+ ClothingCategory (enum name).
CATEGORY_MAP = {
    "inner_top": "tops",
    "mid_layer_top": "tops",
    "bottom": "bottoms",
    "onepiece": "dresses",
    "outerwear": "outerwear",
    "shoes": "shoes",
    "bag": "accessories",
    "accessory": "accessories",
}
GENDER_MAP = {"women's": "women", "men's": "men", "unisex": "unisex"}
SEASON_MAP = {"spring": "spring", "summer": "summer", "autumn": "autumn", "fall": "autumn", "winter": "winter"}
# FashionStylist occasion -> Wardrobe+ OutfitOccasion. "social" -> formal is an
# approximation (dates, parties, gatherings); see reports/dataset_audit.md.
OCCASION_MAP = {
    "business": "business",
    "sports": "sport",
    "social": "formal",
    "daily": "casual",
    "travel": "casual",
    "school": "casual",
    "home": "casual",
}
HOSIERY_SUBTYPES = {"leggings"}
ITEM_SPLIT = re.compile(r"[,，、;\s]+")


def _read_csv(path) -> list[dict]:
    with open(path, encoding="utf-8-sig", newline="") as handle:
        return [{(k or "").strip(): (v or "").strip() for k, v in row.items()} for row in csv.DictReader(handle)]


def _split_labels(value: str) -> list[str]:
    return [part.strip().lower() for part in value.split("/") if part.strip()]


def project_outfit(item_rows: list[dict]) -> tuple[dict | None, list[str], str | None]:
    """Map a source outfit onto one Wardrobe+ candidate shape.

    Returns (slots, notes, exclusion_reason). slots maps app category -> item_id.
    Rules (documented in dataset_audit.md):
      * tops: the outermost visible top layer (first mid_layer_top, else first inner_top)
      * bottoms: leggings/tights dropped when another bottom exists; then the first listed
      * dresses: source "onepiece"; outfits with a onepiece AND a bottom are excluded
      * outerwear: first listed outerwear (optional)
      * shoes: first listed shoes (required)
      * bags and accessories are kept in items.jsonl but never scored
    """
    notes: list[str] = []
    by_source: dict[str, list[dict]] = {}
    for row in item_rows:
        by_source.setdefault(row["source_category"], []).append(row)
    shoes = by_source.get("shoes", [])
    if not shoes:
        return None, notes, "no_shoes"
    if len(shoes) > 1:
        notes.append("extra_shoes_dropped")
    slots: dict[str, str] = {"shoes": shoes[0]["item_id"]}

    onepieces = by_source.get("onepiece", [])
    bottoms = by_source.get("bottom", [])
    tops = by_source.get("mid_layer_top", []) + by_source.get("inner_top", [])
    if onepieces:
        if bottoms:
            return None, notes, "onepiece_with_bottom"
        slots["dresses"] = onepieces[0]["item_id"]
        if len(onepieces) > 1:
            notes.append("extra_onepiece_dropped")
        if tops:
            notes.append("top_under_or_over_dress_dropped")
    else:
        if not tops:
            return None, notes, "no_top"
        if not bottoms:
            return None, notes, "no_bottom"
        if len(tops) > 1:
            notes.append("layered_top_reduced_to_outer_layer")
        slots["tops"] = tops[0]["item_id"]
        if len(bottoms) > 1:
            non_hosiery = [row for row in bottoms if row["subtype"] not in HOSIERY_SUBTYPES]
            chosen = non_hosiery[0] if non_hosiery else bottoms[0]
            notes.append("hosiery_dropped" if non_hosiery and len(non_hosiery) < len(bottoms) else "extra_bottom_dropped")
            slots["bottoms"] = chosen["item_id"]
        else:
            slots["bottoms"] = bottoms[0]["item_id"]
    outerwear = by_source.get("outerwear", [])
    if outerwear:
        slots["outerwear"] = outerwear[0]["item_id"]
        if len(outerwear) > 1:
            notes.append("extra_outerwear_dropped")
    return slots, notes, None


def preprocess(dataset_key: str | None = None) -> dict:
    config = pipeline_config()
    dataset_key = dataset_key or config["dataset"]
    source = datasets_config()[dataset_key]
    normalizer = Normalizer.from_config(vocabulary_config())
    raw_root = RAW_DIR / dataset_key
    if not (raw_root / "download_log.json").exists():
        raise SystemExit("Raw data missing. Run: python -m src.download_data")

    items: list[dict] = []
    outfits: list[dict] = []
    stats: dict = {"subsets": {}, "raw_value_counts": {}}
    subsets = config["training_subsets"] + config["audit_only_subsets"]
    prefix_of = {"Female": "F", "Male": "M", "Child": "C"}

    for subset in subsets:
        meta = source["subsets"][subset]
        looks = _read_csv(raw_root / subset / "look_en.csv")
        labels = _read_csv(raw_root / subset / "label_en.csv")
        prefix = f"fs_{prefix_of[subset]}_"
        sub_stats = {
            "outfits": len(looks),
            "items": len(labels),
            "adult": meta["adult"],
            "missing_values": Counter(),
            "unknown_source_categories": Counter(),
            "duplicate_item_ids": 0,
        }
        item_index: dict[str, dict] = {}
        for row in labels:
            source_id = row["itemID"]
            for field in ("category", "title", "gender", "style", "color"):
                if not row.get(field):
                    sub_stats["missing_values"][field] += 1
            source_category = row["category"].strip().lower()
            category = CATEGORY_MAP.get(source_category)
            if category is None:
                sub_stats["unknown_source_categories"][source_category or "(empty)"] += 1
                category = UNKNOWN
            norm = normalizer.normalize_item(
                {"category": category, "color": row["color"], "style": row["style"], "subcategory": row["title"], "name": row["title"]}
            )
            if norm["subtype"] == UNKNOWN:
                # Titles such as "minimalist basic top" carry no garment noun;
                # the source style text sometimes does ("casual wide-leg trousers").
                norm["subtype"] = normalizer.subtype.lookup(row["style"])
            record = {
                "item_id": prefix + source_id,
                "source_item_id": source_id,
                "subset": subset,
                "adult": meta["adult"],
                "source_category": source_category,
                "category": category,
                "title": row["title"],
                "title_key": normalize_text(row["title"]).strip(),
                "raw_color": row["color"],
                "raw_style": row["style"],
                "gender": GENDER_MAP.get(row["gender"].strip().lower(), UNKNOWN),
                "color": norm["color"],
                "style": norm["style"],
                "subtype": norm["subtype"],
                "season": None,  # FashionStylist has no item-level season; never fabricated.
                "license_tag": source["license_tag"],
            }
            if record["item_id"] in item_index:
                sub_stats["duplicate_item_ids"] += 1
                continue
            item_index[record["item_id"]] = record
            items.append(record)

        referenced = Counter()
        for look in looks:
            refs = [part for part in ITEM_SPLIT.split(look["items"]) if part]
            missing_refs = [ref for ref in refs if prefix + ref not in item_index]
            item_rows = [item_index[prefix + ref] for ref in refs if prefix + ref in item_index]
            referenced.update(prefix + ref for ref in refs)
            seasons = sorted({SEASON_MAP[s] for s in _split_labels(look["season"]) if s in SEASON_MAP},
                             key=["spring", "summer", "autumn", "winter"].index)
            occasions = _split_labels(look["occasion"])
            app_occasion = OCCASION_MAP.get(occasions[0]) if occasions else None
            if not look.get("season"):
                sub_stats["missing_values"]["season"] += 1
            if not look.get("occasion"):
                sub_stats["missing_values"]["occasion"] += 1
            slots, notes, reason = project_outfit(item_rows)
            if missing_refs:
                reason = reason or "missing_item_reference"
            if not meta["adult"]:
                reason = "child_subset_excluded"
            outfits.append(
                {
                    "outfit_id": f"fs_{prefix_of[subset]}_{look['outfitID']}",
                    "subset": subset,
                    "gender_group": meta["gender"],
                    "adult": meta["adult"],
                    "source_item_ids": [row["item_id"] for row in item_rows],
                    "season_raw": look["season"],
                    "seasons": seasons,
                    "occasion_raw": look["occasion"],
                    "occasions": occasions,
                    "app_occasion": app_occasion,
                    "slots": slots,
                    "projection_notes": notes,
                    "exclusion_reason": reason,
                    "license_tag": source["license_tag"],
                }
            )
        sub_stats["items_referenced_more_than_once"] = sum(1 for count in referenced.values() if count > 1)
        sub_stats["items_never_referenced"] = len(set(item_index) - set(referenced))
        sub_stats["missing_values"] = dict(sub_stats["missing_values"])
        sub_stats["unknown_source_categories"] = dict(sub_stats["unknown_source_categories"])
        sub_stats["distinct_raw_colors"] = len({normalize_text(r["color"]) for r in labels})
        sub_stats["distinct_raw_styles"] = len({normalize_text(r["style"]) for r in labels})
        stats["subsets"][subset] = sub_stats

    _deduplicate(outfits, {item["item_id"]: item for item in items}, stats)
    write_jsonl(PROCESSED_DIR / "items.jsonl", items)
    write_jsonl(PROCESSED_DIR / "outfits.jsonl", outfits)
    write_json(PROCESSED_DIR / "preprocess_stats.json", stats)
    return {"items": items, "outfits": outfits, "stats": stats}


def app_signature(outfit: dict, items_by_id: dict) -> tuple:
    """Normalized attributes of the projected outfit; identical signatures are
    indistinguishable to a metadata-only model."""
    parts = []
    for category in sorted(outfit["slots"]):
        item = items_by_id[outfit["slots"][category]]
        parts.append((category, item["color"], item["style"], item["subtype"]))
    return tuple(parts)


def _deduplicate(outfits: list[dict], items_by_id: dict, stats: dict) -> None:
    """Exact duplicates (same source item set) and near-duplicates (identical
    normalized app signature) are removed before splitting; the first
    occurrence in file order is kept."""
    seen_items: dict[tuple, str] = {}
    seen_signature: dict[tuple, str] = {}
    exact = near = 0
    for outfit in outfits:
        if outfit["exclusion_reason"] is not None:
            continue
        key = (outfit["subset"], tuple(sorted(outfit["source_item_ids"])))
        if key in seen_items:
            outfit["exclusion_reason"] = "duplicate_outfit"
            outfit["duplicate_of"] = seen_items[key]
            exact += 1
            continue
        seen_items[key] = outfit["outfit_id"]
        signature = app_signature(outfit, items_by_id)
        if signature in seen_signature:
            outfit["exclusion_reason"] = "near_duplicate_signature"
            outfit["duplicate_of"] = seen_signature[signature]
            near += 1
            continue
        seen_signature[signature] = outfit["outfit_id"]
    stats["duplicates_removed"] = {"exact": exact, "near_duplicate_signature": near}


def main() -> int:
    result = preprocess()
    usable = sum(1 for outfit in result["outfits"] if outfit["exclusion_reason"] is None)
    print(f"items={len(result['items'])} outfits={len(result['outfits'])} usable={usable}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
