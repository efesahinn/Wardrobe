"""Export the selected model to artifacts/model_v1.json plus
artifacts/parity_examples.json for Python-vs-Dart parity tests.

Parity examples contain NO dataset rows: they are built from the
Wardrobe+ demo wardrobe (assets/demo_wardrobe/demo_items.json, owned by the
project), synthetic app-style inputs and hand-written edge cases.
"""

from __future__ import annotations

import gzip
import json
import random
import time
from datetime import datetime, timezone

from .common import ARTIFACTS_DIR, ML_ROOT, datasets_config, load_json, write_json
from .scorer import FEATURE_DEFINITIONS, CompatibilityScorer

SCHEMA_VERSION = "wardrobe-compat/1"


def build_model(vocab, tables, feature_names, params, cfg, stats, meta) -> dict:
    source = datasets_config()[cfg["dataset"]]
    return {
        "schema_version": SCHEMA_VERSION,
        "model_version": cfg["model_version"],
        "model_type": "logistic_regression",
        "created_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "training_dataset_description": {
            "dataset": source["name"],
            "homepage": source["homepage"],
            "pinned_commit": source["pinned_commit"],
            "license": source["license"],
            "license_url": source["license_url"],
            "commercial_use_allowed": source["commercial_use"],
            "attribution": source["attribution"],
            "subsets_used": cfg["training_subsets"],
            "train_outfits": meta["train_outfits"],
            "train_outfits_by_gender": meta["train_outfits_by_gender"],
            "positives": "expert-composed outfits projected to the Wardrobe+ candidate shape (top+bottom+shoes or dress+shoes, optional outerwear)",
            "negatives": meta["train_negatives_by_type"],
            "notes": [
                "No item-level season labels exist in the source; season is NOT learned and stays in the app's rules.",
                "Women's outfits are autumn/winter only and men's outfits are mostly autumn/winter; summer looks are barely represented.",
                "Model parameters and tables are derived from CC BY-NC 4.0 data; treat this file as non-commercial (see ml/reports/licensing.md).",
            ],
        },
        "normalization_vocabulary": {
            "text_normalization": vocab["text_normalization"],
            "scored_categories": vocab["scored_categories"],
            "ignored_categories": vocab["ignored_categories"],
            "neutral_colors": vocab["neutral_colors"],
            "unknown_value": "unknown",
            "subtype_source_fields": ["subcategory", "name"],
            "color": vocab["color"],
            "style": vocab["style"],
            "subtype": vocab["subtype"],
        },
        "compatibility_tables": {
            name: {
                "description": f"Symmetric smoothed PMI ln((n_ab+k)/(e_ab+k)), k={cfg['pmi_smoothing_k']}, fit on training outfits only",
                "keys": table["keys"],
                "matrix": table["matrix"],
            }
            for name, table in tables.items()
        },
        "feature_names": list(feature_names),
        "feature_order": list(feature_names),
        "feature_definitions": {name: FEATURE_DEFINITIONS[name] for name in feature_names},
        "model_parameters": {
            "standardization": "z_i = (x_i - feature_means[i]) / feature_scales[i]",
            "link": "logit = intercept + sum_i coefficients[i] * z_i; score = 1 / (1 + exp(-logit))",
            **params,
        },
        "missing_value_handling": {
            "color": "Empty, unrecognised or non-ASCII color text -> 'unknown'. Pairs with an unknown color are skipped in color and slot_color tables; unknown_color_rate counts them.",
            "style": "Null/empty/unrecognised style -> 'unknown'. Pairs with an unknown style are skipped in the style table and never count as a conflict.",
            "subtype": "Looked up in subcategory, then name; otherwise 'unknown' and skipped in the subtype table.",
            "empty_pair_set": "Mean and min of a table are 0.0 when no pair has both values known (0 = neutral PMI).",
            "category": "Only scored_categories are used; accessories and anything else are ignored. No scored item -> no score (caller must fall back).",
        },
        "output": {
            "score": "probability-like compatibility in (0, 1); higher = more compatible",
            "logit": "unbounded; use for ranking or the hybrid blend",
            "calibration": "Trained with balanced class weights against synthetic negatives; compare scores between candidates, do not read them as absolute probabilities.",
        },
        "model_metadata": {
            "pipeline": "ml/src/run_pipeline.py",
            "seed": meta["seed"],
            "selected_feature_set": meta["selected_feature_set"],
            "regularization_C": meta["C"],
            "train_rows": meta["train_rows"],
            "test_auc": round(meta["test_auc"], 4),
            "test_pick_missing_item_accuracy": round(meta["test_fitb"], 4),
            "current_engine_test_auc": round(meta["engine_test_auc"], 4),
            "current_engine_test_pick_missing_item_accuracy": round(meta["engine_test_fitb"], 4),
            "recommended_hybrid_lambda": meta["hybrid_lambda"],
            "parity_tolerance": 1e-9,
        },
    }


# ---------------------------------------------------------------- parity examples
def _demo_items() -> list[dict]:
    path = ML_ROOT.parent / "assets" / "demo_wardrobe" / "demo_items.json"
    with open(path, encoding="utf-8-sig") as handle:
        entries = json.load(handle)
    return [
        {"id": e["id"], "category": e["category"], "name": e["name"], "subcategory": e.get("subcategory"), "color": e["color"], "style": e.get("style")}
        for e in entries
    ]


SYNTH_COLORS = ["Black", "white", "GREY", "Navy Blue", "light-blue", "Off-White", "Camel", "Burgundy", "olive green", "Blush Pink",
                "Mustard", "rust", "Lavender", "Multicolor", "", "Charcoal", "Denim", "Kırmızı", "navy", "Tan"]
SYNTH_STYLES = [None, "", "Casual", "Smart Casual", "Business", "formal", "Elegant", "sporty", "Streetwear", "Vintage", "minimalist",
                "Bohemian", "outdoor", "everyday", "Office", "cute", "Grunge", "Preppy", "relaxed"]
SYNTH_TYPES = {
    "tops": ["T-Shirt", "Oxford Shirt", "Hoodie", "Cable Knit Sweater", "Tank Top", "Polo Shirt", "Blouse", "Top", None],
    "bottoms": ["Jeans", "Chinos", "Pleated Skirt", "Shorts", "Joggers", "Wide-leg Trousers", None],
    "dresses": ["Midi Dress", "Jumpsuit", None],
    "outerwear": ["Trench Coat", "Denim Jacket", "Blazer", "Puffer Jacket", "Cardigan", "Gilet", None],
    "shoes": ["Sneakers", "Chelsea Boots", "Loafers", "Heels", "Ballet Flats", "Sandals", "Derby Shoes", None],
}


def _synthetic_item(rng, category, index):
    kind = rng.choice(SYNTH_TYPES[category])
    color = rng.choice(SYNTH_COLORS)
    return {
        "id": f"synth_{index}_{category}",
        "category": category,
        "name": f"{color} {kind or 'piece'}".strip(),
        "subcategory": kind if rng.random() < 0.7 else None,
        "color": color,
        "style": rng.choice(SYNTH_STYLES),
    }


def parity_cases(seed: int) -> list[dict]:
    demo = _demo_items()
    by_cat: dict[str, list[dict]] = {}
    for item in demo:
        by_cat.setdefault(item["category"], []).append(item)
    cases = []
    outer = by_cat.get("outerwear", [])
    n = 0
    for top in by_cat.get("tops", []):
        for bottom in by_cat.get("bottoms", []):
            for shoe in by_cat.get("shoes", []):
                cases.append({"id": f"demo_{n:03d}", "description": "demo wardrobe base outfit", "items": [top, bottom, shoe]})
                if outer:
                    cases.append({"id": f"demo_{n:03d}_outer", "description": "demo wardrobe with outerwear",
                                  "items": [top, bottom, shoe, outer[n % len(outer)]]})
                n += 1
    rng = random.Random(f"{seed}:parity")
    for index in range(80):
        if rng.random() < 0.2:
            categories = ["dresses", "shoes"] + (["outerwear"] if rng.random() < 0.5 else [])
        else:
            categories = ["tops", "bottoms", "shoes"] + (["outerwear"] if rng.random() < 0.5 else [])
        items = [_synthetic_item(rng, c, index) for c in categories]
        rng.shuffle(items)  # input order must not matter
        cases.append({"id": f"synthetic_{index:03d}", "description": "synthetic app-style input, shuffled order", "items": items})

    def item(category, color, style=None, subcategory=None, name="Item"):
        return {"category": category, "color": color, "style": style, "subcategory": subcategory, "name": name}

    edge = [
        ("edge_accessory_ignored", "accessories are ignored", [item("tops", "White", "Casual", "T-Shirt"), item("bottoms", "Blue", None, "Jeans"), item("shoes", "White", None, "Sneakers"), item("accessories", "Silver", None, "Watch")]),
        ("edge_reordered", "same outfit, shoes listed first", [item("shoes", "White", None, "Sneakers"), item("bottoms", "Blue", None, "Jeans"), item("tops", "White", "Casual", "T-Shirt")]),
        ("edge_grey_spelling", "GREY == gray", [item("tops", "GREY", None, "Sweatshirt"), item("bottoms", "Black", None, "Pants"), item("shoes", "white", None, "Sneakers")]),
        ("edge_all_unknown", "nothing recognised", [item("tops", "Multicolor", "", None, "Thing"), item("bottoms", "", None, None, "Other"), item("shoes", "???", "zzz", None, "Stuff")]),
        ("edge_non_ascii", "non-ASCII color text is unknown", [item("tops", "Kırmızı", None, "Gömlek"), item("bottoms", "Siyah", None, "Pantolon"), item("shoes", "Beyaz", None, "Ayakkabı")]),
        ("edge_dress", "dress outfit", [item("dresses", "Black", "Elegant", "Midi Dress"), item("shoes", "Black", None, "Heels")]),
        ("edge_dress_outer", "dress outfit with outerwear", [item("dresses", "Navy", "formal", "Dress"), item("shoes", "Brown", None, "Boots"), item("outerwear", "Camel", None, "Trench Coat")]),
        ("edge_single_item", "one scored item: no pairs", [item("shoes", "Red", "sporty", "Sneakers")]),
        ("edge_name_fallback", "subtype from name when subcategory empty", [item("tops", "White", None, "", "White Oxford Shirt"), item("bottoms", "Navy", None, None, "Navy Chinos"), item("shoes", "Brown", None, None, "Brown Loafers")]),
        ("edge_smart_casual", "multi-word style beats low-priority casual", [item("tops", "Light Blue", "Smart Casual", "Shirt"), item("bottoms", "Beige", "casual", "Chinos"), item("shoes", "Brown", "Business", "Derby Shoes")]),
        ("edge_style_conflict", "conflicting known styles", [item("tops", "Black", "Streetwear", "Hoodie"), item("bottoms", "Black", "Elegant", "Trousers"), item("shoes", "White", "sporty", "Sneakers"), item("outerwear", "Green", "Vintage", "Jacket")]),
        ("edge_bright", "several accent colors", [item("tops", "Yellow", None, "T-Shirt"), item("bottoms", "Red", None, "Shorts"), item("shoes", "Green", None, "Sneakers"), item("outerwear", "Purple", None, "Jacket")]),
        ("error_only_accessories", "no scored item -> no score", [item("accessories", "Black", None, "Sunglasses")]),
        ("error_empty", "empty outfit -> no score", []),
    ]
    for case_id, description, items in edge:
        cases.append({"id": case_id, "description": description, "items": items})
    return cases


def build_parity(model: dict, seed: int) -> dict:
    scorer = CompatibilityScorer(model)
    out = []
    for case in parity_cases(seed):
        items = [{k: v for k, v in i.items() if k in ("category", "color", "style", "subcategory", "name")} for i in case["items"]]
        entry = {"id": case["id"], "description": case["description"], "items": items}
        try:
            result = scorer.score(items)
        except ValueError:
            entry["expected"] = {"error": "no_scored_items"}
        else:
            entry["expected"] = {
                "normalized": result["normalized"],
                "features": dict(zip(scorer.feature_order, result["features"])),
                "logit": result["logit"],
                "score": result["score"],
            }
        out.append(entry)
    return {
        "schema_version": SCHEMA_VERSION,
        "model_version": model["model_version"],
        "tolerance": 1e-9,
        "description": "Inputs use Wardrobe+ field names (category = ClothingCategory enum name). Expected values come from ml/src/scorer.py reading model_v1.json.",
        "examples": out,
    }


def worked_example(model: dict) -> dict:
    """Step-by-step computation for one demo outfit, for the integration
    contract. Generated from the real model so it can never drift."""
    scorer = CompatibilityScorer(model)
    demo = {i["name"]: i for i in _demo_items()}
    items = [
        {k: demo[name][k] for k in ("category", "color", "style", "subcategory", "name")}
        for name in ("Navy Coat", "White Shirt", "Beige Chinos", "Brown Loafers")
    ]
    result = scorer.score(items)
    params = model["model_parameters"]
    steps = []
    for name, value, mean, scale, coef in zip(scorer.feature_order, result["features"], params["feature_means"], params["feature_scales"], params["coefficients"]):
        z = (value - mean) / scale
        steps.append({"feature": name, "x": value, "mean": mean, "scale": scale, "z": z, "coefficient": coef, "contribution": coef * z})
    normalized = result["normalized"]
    pairs = []
    for i in range(len(normalized)):
        for j in range(i + 1, len(normalized)):
            a, b = normalized[i], normalized[j]
            table = model["compatibility_tables"]["color"]
            pairs.append({
                "pair": [a["category"], b["category"]],
                "colors": [a["color"], b["color"]],
                "color_pmi": table["matrix"][table["keys"].index(a["color"])][table["keys"].index(b["color"])],
            })
    return {
        "description": "Generated by ml/src/export_model.py from artifacts/model_v1.json. Input items come from the Wardrobe+ demo wardrobe; the caller passes them in any order.",
        "model_version": model["model_version"],
        "input_items": items,
        "step1_normalized_and_ordered": normalized,
        "step2_color_pairs": pairs,
        "step3_features": steps,
        "step4_logit": {"intercept": params["intercept"], "sum_of_contributions": sum(s["contribution"] for s in steps), "logit": result["logit"]},
        "step5_score": result["score"],
        "hybrid_points_example": {
            "lambda": model["model_metadata"]["recommended_hybrid_lambda"],
            "points": "(lambda * logit).round()  // Dart rounding: half away from zero",
        },
    }


def export(vocab, tables, feature_names, params, cfg, stats, meta) -> dict:
    model = build_model(vocab, tables, feature_names, params, cfg, stats, meta)
    model_path = ARTIFACTS_DIR / "model_v1.json"
    write_json(model_path, model, indent=None)
    model = load_json(model_path)  # parity is generated from the file as written
    parity = build_parity(model, cfg["seed"])
    write_json(ARTIFACTS_DIR / "parity_examples.json", parity, indent=None)
    write_json(ARTIFACTS_DIR / "worked_example.json", worked_example(model), indent=2)
    raw = model_path.read_bytes()
    return {
        "model": model,
        "model_bytes": len(raw),
        "model_gzip_bytes": len(gzip.compress(raw, mtime=0)),
        "parity_count": len(parity["examples"]),
    }


def benchmark_wardrobe(seed: int = 7) -> dict[str, list[dict]]:
    """12 tops, 8 bottoms, 6 shoes, 4 outerwear -> 12*8*6*(4+1) = 2,880 candidates
    (the shortlist size proposed in the research report)."""
    rng = random.Random(seed)
    counts = {"tops": 12, "bottoms": 8, "shoes": 6, "outerwear": 4}
    return {c: [_synthetic_item(rng, c, i) for i in range(n)] for c, n in counts.items()}


def python_latency(scorer: CompatibilityScorer, repeats: int = 5) -> dict:
    wardrobe = benchmark_wardrobe()
    combos = []
    for top in wardrobe["tops"]:
        for bottom in wardrobe["bottoms"]:
            for shoe in wardrobe["shoes"]:
                combos.append([top, bottom, shoe])
                for outer in wardrobe["outerwear"]:
                    combos.append([top, bottom, shoe, outer])
    timings = []
    for _ in range(repeats):
        start = time.perf_counter()
        for combo in combos:
            scorer.score(combo)
        timings.append(time.perf_counter() - start)
    best = min(timings)
    # Recommended app path: normalize each wardrobe item once, then score.
    cache = {id(item): scorer.normalize_item(item) for items in wardrobe.values() for item in items}
    order = scorer.scored_categories
    cached_timings = []
    for _ in range(repeats):
        start = time.perf_counter()
        for combo in combos:
            normalized = sorted((cache[id(item)] for item in combo), key=lambda x: order.index(x["category"]))
            scorer.sigmoid(scorer.score_normalized(normalized))
        cached_timings.append(time.perf_counter() - start)
    cached = min(cached_timings)
    return {
        "candidates": len(combos),
        "best_total_ms": round(best * 1000, 2),
        "per_outfit_us": round(best / len(combos) * 1e6, 2),
        "cached_normalization_total_ms": round(cached * 1000, 2),
        "cached_normalization_per_outfit_us": round(cached / len(combos) * 1e6, 2),
        "note": "CPython, single thread, best of 5. First figure re-normalizes item text for every candidate; second normalizes each item once.",
    }
