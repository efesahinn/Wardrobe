"""Reference compatibility scorer that works directly from a model dict
(the same structure as artifacts/model_v1.json).

This file is the executable specification for the Dart port: it uses only
the Python standard library, iterates in a fixed order and performs the same
floating-point operations in the same sequence that the contract
(reports/integration_contract.md) prescribes. Training and evaluation use
these same functions to compute features, so the exported model scores
exactly what was evaluated.
"""

from __future__ import annotations

import math

from .normalization import UNKNOWN, KeywordTable

# Every feature this pipeline can compute, in canonical order. A model uses
# the subset listed in model["feature_order"].
ALL_FEATURES = (
    "color_pmi_mean",
    "color_pmi_min",
    "slot_color_pmi_mean",
    "slot_color_pmi_min",
    "style_pmi_mean",
    "style_pmi_min",
    "subtype_pmi_mean",
    "subtype_pmi_min",
    "accent_color_count",
    "distinct_color_count",
    "distinct_style_count",
    "style_conflict_rate",
    "unknown_color_rate",
    "unknown_style_rate",
    "unknown_subtype_rate",
    "has_outerwear",
    "is_dress_outfit",
)

FEATURE_DEFINITIONS = {
    "color_pmi_mean": "Mean of compatibility_tables.color over item pairs where both colors are known; 0 if no such pair.",
    "color_pmi_min": "Minimum of compatibility_tables.color over the same pairs; 0 if no such pair.",
    "slot_color_pmi_mean": "Mean of compatibility_tables.slot_color with keys 'category|color' over pairs with both colors known; 0 if none.",
    "slot_color_pmi_min": "Minimum of compatibility_tables.slot_color over the same pairs; 0 if none.",
    "style_pmi_mean": "Mean of compatibility_tables.style over pairs where both styles are known; 0 if none.",
    "style_pmi_min": "Minimum of compatibility_tables.style over the same pairs; 0 if none.",
    "subtype_pmi_mean": "Mean of compatibility_tables.subtype over pairs where both subtypes are known; 0 if none.",
    "subtype_pmi_min": "Minimum of compatibility_tables.subtype over the same pairs; 0 if none.",
    "accent_color_count": "Number of distinct known colors that are not in neutral_colors.",
    "distinct_color_count": "Number of distinct known colors.",
    "distinct_style_count": "Number of distinct known styles.",
    "style_conflict_rate": "Pairs whose styles are both known and different, divided by the number of pairs (0 if fewer than 2 items).",
    "unknown_color_rate": "Items with color 'unknown' divided by the number of scored items.",
    "unknown_style_rate": "Items with style 'unknown' divided by the number of scored items.",
    "unknown_subtype_rate": "Items with subtype 'unknown' divided by the number of scored items.",
    "has_outerwear": "1.0 if any scored item has category 'outerwear', else 0.0.",
    "is_dress_outfit": "1.0 if any scored item has category 'dresses', else 0.0.",
}

TABLE_NAMES = ("color", "slot_color", "style", "subtype")


class CompatibilityScorer:
    def __init__(self, model: dict) -> None:
        self.model = model
        vocab = model["normalization_vocabulary"]
        self.color_table = KeywordTable.from_config(vocab["color"])
        self.style_table = KeywordTable.from_config(vocab["style"])
        self.subtype_table = KeywordTable.from_config(vocab["subtype"])
        self.scored_categories = list(vocab["scored_categories"])
        self.neutral = set(vocab["neutral_colors"])
        self.tables = {}
        for name in TABLE_NAMES:
            table = model["compatibility_tables"][name]
            self.tables[name] = ({key: index for index, key in enumerate(table["keys"])}, table["matrix"])
        params = model.get("model_parameters")
        self.feature_order = list(model.get("feature_order", ALL_FEATURES))
        self.params = params

    # -- step 1: normalization -------------------------------------------------
    def normalize_item(self, item: dict) -> dict:
        subtype = self.subtype_table.lookup(item.get("subcategory"))
        if subtype == UNKNOWN:
            subtype = self.subtype_table.lookup(item.get("name"))
        return {
            "category": item.get("category"),
            "color": self.color_table.lookup(item.get("color")),
            "style": self.style_table.lookup(item.get("style")),
            "subtype": subtype,
        }

    def scored_items(self, items: list[dict]) -> list[dict]:
        """Raw Wardrobe+ items -> normalized scored items. Accessories and
        unrecognised categories are dropped; the rest are stably sorted by
        their category's position in scored_categories so the score does not
        depend on the order the caller lists items in."""
        kept = [i for i in items if i.get("category") in self.scored_categories]
        kept.sort(key=lambda i: self.scored_categories.index(i["category"]))
        return [self.normalize_item(i) for i in kept]

    # -- step 2: features ------------------------------------------------------
    def _table_stats(self, name: str, keys: list) -> tuple[float, float]:
        index, matrix = self.tables[name]
        total = 0.0
        count = 0
        minimum = math.inf
        n = len(keys)
        for i in range(n):
            for j in range(i + 1, n):
                a, b = keys[i], keys[j]
                if a is None or b is None:
                    continue
                ia, ib = index.get(a), index.get(b)
                if ia is None or ib is None:
                    continue
                value = matrix[ia][ib]
                total += value
                count += 1
                if value < minimum:
                    minimum = value
        if count == 0:
            return 0.0, 0.0
        return total / count, minimum

    def compute_all_features(self, normalized: list[dict]) -> dict:
        n = len(normalized)
        if n == 0:
            raise ValueError("No scored items")
        colors = [x["color"] for x in normalized]
        styles = [x["style"] for x in normalized]
        subtypes = [x["subtype"] for x in normalized]
        known = lambda value: None if value == UNKNOWN else value  # noqa: E731
        features = {}
        features["color_pmi_mean"], features["color_pmi_min"] = self._table_stats("color", [known(c) for c in colors])
        slot_keys = [None if x["color"] == UNKNOWN else f"{x['category']}|{x['color']}" for x in normalized]
        features["slot_color_pmi_mean"], features["slot_color_pmi_min"] = self._table_stats("slot_color", slot_keys)
        features["style_pmi_mean"], features["style_pmi_min"] = self._table_stats("style", [known(s) for s in styles])
        features["subtype_pmi_mean"], features["subtype_pmi_min"] = self._table_stats("subtype", [known(s) for s in subtypes])
        known_colors = {c for c in colors if c != UNKNOWN}
        known_styles = {s for s in styles if s != UNKNOWN}
        features["accent_color_count"] = float(len({c for c in known_colors if c not in self.neutral}))
        features["distinct_color_count"] = float(len(known_colors))
        features["distinct_style_count"] = float(len(known_styles))
        pairs = 0
        conflicts = 0
        for i in range(n):
            for j in range(i + 1, n):
                pairs += 1
                if styles[i] != UNKNOWN and styles[j] != UNKNOWN and styles[i] != styles[j]:
                    conflicts += 1
        features["style_conflict_rate"] = conflicts / pairs if pairs else 0.0
        features["unknown_color_rate"] = sum(1 for c in colors if c == UNKNOWN) / n
        features["unknown_style_rate"] = sum(1 for s in styles if s == UNKNOWN) / n
        features["unknown_subtype_rate"] = sum(1 for s in subtypes if s == UNKNOWN) / n
        features["has_outerwear"] = 1.0 if any(x["category"] == "outerwear" for x in normalized) else 0.0
        features["is_dress_outfit"] = 1.0 if any(x["category"] == "dresses" for x in normalized) else 0.0
        return features

    def feature_vector(self, normalized: list[dict]) -> list[float]:
        features = self.compute_all_features(normalized)
        return [features[name] for name in self.feature_order]

    # -- step 3: logistic regression --------------------------------------------
    def logit(self, vector: list[float]) -> float:
        params = self.params
        z = params["intercept"]
        for value, mean, scale, coef in zip(vector, params["feature_means"], params["feature_scales"], params["coefficients"]):
            z += coef * ((value - mean) / scale)
        return z

    @staticmethod
    def sigmoid(z: float) -> float:
        if z >= 0:
            return 1.0 / (1.0 + math.exp(-z))
        e = math.exp(z)
        return e / (1.0 + e)

    def score(self, items: list[dict]) -> dict:
        """Raw Wardrobe+ items (dicts with category/color/style/subcategory/name)
        -> {'score', 'logit', 'features', 'normalized'}."""
        normalized = self.scored_items(items)
        vector = self.feature_vector(normalized)
        z = self.logit(vector)
        return {"score": self.sigmoid(z), "logit": z, "features": vector, "normalized": normalized}

    def score_normalized(self, normalized: list[dict]) -> float:
        return self.logit(self.feature_vector(normalized))
