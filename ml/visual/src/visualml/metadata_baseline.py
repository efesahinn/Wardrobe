"""Metadata-only baseline for datasets without Wardrobe+ style tags (Polyvore).

It follows the design of ml/src (pair co-occurrence tables + logistic
regression) but only uses what Polyvore metadata provides: the fine category
and a colour word parsed from the item title with ml/configs/vocabulary.json.
It is NOT the FashionStylist model_v1 (that needs style and subtype tags) and
its numbers must not be compared with ml/README.md.

Pair score for attribute t: M_t(a, b) = ln((n_ab + k) / (e_ab + k)), counted
on training positives only, out-of-fold for the rows the regression is fitted
on. Outfit features: mean, min and max pair score per attribute, plus item
count.
"""

from __future__ import annotations

import json
import math
import re
from collections import Counter
from itertools import combinations

import numpy as np
from sklearn.linear_model import LogisticRegression
from sklearn.preprocessing import StandardScaler

from .common import ML_ROOT
from .metrics import auc

ATTRIBUTES = ("fine", "color", "fine_color")


def load_color_phrases() -> list[tuple[str, str]]:
    vocab = json.loads((ML_ROOT / "configs" / "vocabulary.json").read_text(encoding="utf-8"))
    phrases = [(p.lower(), v) for p, v in vocab["color"]["phrases"]]
    return sorted(phrases, key=lambda pv: -len(pv[0]))


def color_from_text(text: str, phrases: list[tuple[str, str]]) -> str:
    lowered = " " + re.sub(r"[^a-z]+", " ", (text or "").lower()) + " "
    for phrase, value in phrases:
        if f" {phrase} " in lowered:
            return value
    return "unknown"


class PairTable:
    def __init__(self, k: float = 2.0):
        self.k = k
        self.pairs = Counter()
        self.ends = Counter()
        self.total = 0

    def add(self, values: list[str]) -> None:
        for a, b in combinations(values, 2):
            self.pairs[tuple(sorted((a, b)))] += 1
            self.ends[a] += 1
            self.ends[b] += 1
            self.total += 1

    def score(self, a: str, b: str) -> float:
        if self.total == 0:
            return 0.0
        n = self.pairs.get(tuple(sorted((a, b))), 0)
        pa, pb = self.ends.get(a, 0) / (2 * self.total), self.ends.get(b, 0) / (2 * self.total)
        expected = self.total * pa * pb * (1 if a == b else 2)
        return math.log((n + self.k) / (expected + self.k))


class MetadataBaseline:
    def __init__(self, attributes: dict[str, dict[str, str]], k: float = 2.0, folds: int = 5, c_grid=(0.01, 0.1, 1.0, 10.0)):
        self.attributes = attributes  # item_id -> {"fine": ..., "color": ...}
        self.k, self.folds, self.c_grid = k, folds, c_grid
        self.tables = None
        self.model = None
        self.scaler = None
        self.C = None

    def _values(self, item_id: str, attribute: str) -> str:
        a = self.attributes[item_id]
        return f"{a['fine']}|{a['color']}" if attribute == "fine_color" else a[attribute]

    def _tables(self, outfits) -> dict:
        tables = {t: PairTable(self.k) for t in ATTRIBUTES}
        for items in outfits:
            for t in ATTRIBUTES:
                tables[t].add([self._values(i, t) for i in items])
        return tables

    def features(self, items, tables) -> list[float]:
        row = []
        for t in ATTRIBUTES:
            values = [self._values(i, t) for i in items]
            scores = [tables[t].score(a, b) for a, b in combinations(values, 2)] or [0.0]
            row += [float(np.mean(scores)), float(np.min(scores)), float(np.max(scores))]
        row.append(float(len(items)))
        return row

    def fit(self, train_outfits: dict[str, tuple], train_examples, val_examples) -> "MetadataBaseline":
        """train_outfits: outfit_id -> positive items. Rows from an outfit use
        tables built without that outfit's fold (out-of-fold)."""
        ids = sorted(train_outfits)
        fold_of = {o: i % self.folds for i, o in enumerate(ids)}
        fold_tables = [self._tables([train_outfits[o] for o in ids if fold_of[o] != f]) for f in range(self.folds)]
        X = np.array([self.features(e.items, fold_tables[fold_of[e.outfit_id]]) for e in train_examples])
        y = np.array([e.label for e in train_examples])
        self.tables = self._tables([train_outfits[o] for o in ids])
        self.scaler = StandardScaler().fit(X)
        Xv = self.scaler.transform(np.array([self.features(e.items, self.tables) for e in val_examples]))
        yv = np.array([e.label for e in val_examples])
        best = None
        for C in self.c_grid:
            model = LogisticRegression(C=C, max_iter=2000).fit(self.scaler.transform(X), y)
            value = auc(yv, model.decision_function(Xv))
            if best is None or value > best[0] + 1e-4:
                best = (value, C, model)
        self.val_auc, self.C, self.model = best
        return self

    def __call__(self, item_tuples) -> np.ndarray:
        X = np.array([self.features(items, self.tables) for items in item_tuples])
        return self.model.decision_function(self.scaler.transform(X))
