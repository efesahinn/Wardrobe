"""Pair compatibility tables (fit on training positives only) and design
matrices built with the reference scorer.

Pair table for attribute values a, b (symmetric):
    M(a, b) = ln( (n_ab + k) / (e_ab + k) )
where n_ab counts ordered co-occurrences of a and b in real training
outfits, e_ab = m_a * m_b / N is the count expected under independence
(m_a = row total, N = grand total) and k is a smoothing constant. Values
are rounded to `decimals` here so training, export and Dart all read the
same numbers.

Training rows use OUT-OF-FOLD tables: the tables for an outfit (and the
negatives derived from it) are fit without that outfit, so the model does
not learn from features that already contain its own label.
"""

from __future__ import annotations

import math

from .normalization import UNKNOWN
from .scorer import CompatibilityScorer


def table_keys(vocab: dict) -> dict[str, list[str]]:
    colors = list(vocab["color"]["values"])
    return {
        "color": colors,
        "slot_color": [f"{cat}|{color}" for cat in vocab["scored_categories"] for color in colors],
        "style": list(vocab["style"]["values"]),
        "subtype": list(vocab["subtype"]["values"]),
    }


def _item_key(name: str, item: dict) -> str | None:
    if name == "slot_color":
        return None if item["color"] == UNKNOWN else f"{item['category']}|{item['color']}"
    value = item[name]
    return None if value == UNKNOWN else value


def fit_tables(outfits_normalized: list[list[dict]], vocab: dict, k: float, decimals: int) -> dict:
    tables = {}
    for name, keys in table_keys(vocab).items():
        index = {key: i for i, key in enumerate(keys)}
        size = len(keys)
        counts = [[0.0] * size for _ in range(size)]
        for items in outfits_normalized:
            ks = [_item_key(name, item) for item in items]
            for i in range(len(ks)):
                for j in range(i + 1, len(ks)):
                    a, b = ks[i], ks[j]
                    if a is None or b is None:
                        continue
                    ia, ib = index[a], index[b]
                    counts[ia][ib] += 1.0
                    counts[ib][ia] += 1.0
        row = [sum(r) for r in counts]
        total = sum(row)
        matrix = []
        for ia in range(size):
            out_row = []
            for ib in range(size):
                expected = row[ia] * row[ib] / total if total else 0.0
                value = math.log((counts[ia][ib] + k) / (expected + k))
                out_row.append(round(value, decimals) + 0.0)
            matrix.append(out_row)
        tables[name] = {"keys": keys, "matrix": matrix, "pair_observations": int(total / 2)}
    return tables


def feature_model(vocab: dict, tables: dict) -> dict:
    """A model dict sufficient for computing features (no parameters yet)."""
    return {"normalization_vocabulary": vocab, "compatibility_tables": tables}


def normalized_items(slots: dict, items_by_id: dict, scored_categories: list[str]) -> list[dict]:
    """Projected outfit -> normalized item list in canonical category order
    (the order Wardrobe+ builds candidates in: tops, bottoms, dresses,
    outerwear, shoes)."""
    out = []
    for category in scored_categories:
        if category in slots:
            item = items_by_id[slots[category]]
            out.append({"category": category, "color": item["color"], "style": item["style"], "subtype": item["subtype"]})
    return out


def all_feature_rows(examples, items_by_id, scorer: CompatibilityScorer) -> list[dict]:
    rows = []
    for example in examples:
        normalized = normalized_items(example["slots"], items_by_id, scorer.scored_categories)
        rows.append(scorer.compute_all_features(normalized))
    return rows
