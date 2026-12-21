"""Training-set assembly (out-of-fold tables), logistic regression and the
optional boosted-tree comparison."""

from __future__ import annotations

import numpy as np
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.linear_model import LogisticRegression

from .feature_engineering import all_feature_rows, feature_model, fit_tables, normalized_items
from .negatives import build_examples, build_fitb
from .scorer import ALL_FEATURES, CompatibilityScorer
from .splitting import kfold_groups, link_groups

COLOR_FEATURES = [
    "color_pmi_mean", "color_pmi_min", "slot_color_pmi_mean", "slot_color_pmi_min",
    "accent_color_count", "distinct_color_count", "unknown_color_rate",
]
STYLE_FEATURES = ["style_pmi_mean", "style_pmi_min", "distinct_style_count", "style_conflict_rate", "unknown_style_rate"]
FEATURE_SETS = {
    "color_only": COLOR_FEATURES,
    "style_only": STYLE_FEATURES,
    "color_style": COLOR_FEATURES + STYLE_FEATURES,
    "full": list(ALL_FEATURES),
}


def to_matrix(rows: list[dict], names: list[str]) -> np.ndarray:
    return np.array([[row[name] for name in names] for row in rows], dtype=float)


class StandardizedLogistic:
    """Logistic regression on z-scored features; exports plain parameters."""

    def __init__(self, c: float) -> None:
        self.c = c

    def fit(self, x: np.ndarray, y: np.ndarray) -> "StandardizedLogistic":
        self.means = x.mean(axis=0)
        std = x.std(axis=0)
        self.scales = np.where(std > 1e-12, std, 1.0)
        z = (x - self.means) / self.scales
        # scikit-learn >= 1.10 names the inverse regularization strength
        # alpha = 1 / C; the config keeps the familiar C grid.
        model = LogisticRegression(alpha=1.0 / self.c, class_weight="balanced", max_iter=10000)
        model.fit(z, y)
        self.coef = model.coef_[0].copy()
        self.intercept = float(model.intercept_[0])
        return self

    def decision(self, x: np.ndarray) -> np.ndarray:
        return self.intercept + ((x - self.means) / self.scales) @ self.coef

    def parameters(self) -> dict:
        return {
            "intercept": float(self.intercept),
            "coefficients": [float(v) for v in self.coef],
            "feature_means": [float(v) for v in self.means],
            "feature_scales": [float(v) for v in self.scales],
        }


class BoostedTrees:
    def __init__(self, cfg: dict, seed: int) -> None:
        self.model = HistGradientBoostingClassifier(
            max_iter=cfg["max_iter"],
            learning_rate=cfg["learning_rate"],
            max_leaf_nodes=cfg["max_leaf_nodes"],
            min_samples_leaf=cfg["min_samples_leaf"],
            class_weight="balanced",
            random_state=seed,
        )

    def fit(self, x, y):
        self.model.fit(x, y)
        return self

    def decision(self, x):
        return self.model.decision_function(x)


def outfits_normalized(outfits, items_by_id, scored_categories):
    return [normalized_items(o["slots"], items_by_id, scored_categories) for o in outfits]


def prepare(train_outfits, eval_sets, items_by_id, vocab, cfg, seed, tag="main"):
    """Build training rows with out-of-fold tables and evaluation rows with
    tables fit on all training outfits.

    eval_sets: {name: outfits}. Returns a dict with examples, feature rows,
    FITB questions and the full-train tables.
    """
    k = cfg["pmi_smoothing_k"]
    decimals = cfg["table_decimals"]
    attempts = cfg["max_resample_attempts"]
    scored = vocab["scored_categories"]

    train_examples = build_examples(train_outfits, items_by_id, cfg["train_negatives_per_type"], seed, attempts, f"{tag}:train")
    group_of = link_groups(train_outfits)
    fold_of = kfold_groups([o["outfit_id"] for o in train_outfits], group_of, cfg["oof_folds"], seed)
    train_rows: list[dict | None] = [None] * len(train_examples)
    for fold in range(cfg["oof_folds"]):
        fit_on = [o for o in train_outfits if fold_of[o["outfit_id"]] != fold]
        tables = fit_tables(outfits_normalized(fit_on, items_by_id, scored), vocab, k, decimals)
        scorer = CompatibilityScorer(feature_model(vocab, tables))
        idx = [i for i, e in enumerate(train_examples) if fold_of[e["outfit_id"]] == fold]
        rows = all_feature_rows([train_examples[i] for i in idx], items_by_id, scorer)
        for i, row in zip(idx, rows):
            train_rows[i] = row

    full_tables = fit_tables(outfits_normalized(train_outfits, items_by_id, scored), vocab, k, decimals)
    full_scorer = CompatibilityScorer(feature_model(vocab, full_tables))
    evaluated = {}
    for name, outfits in eval_sets.items():
        examples = build_examples(outfits, items_by_id, cfg["eval_negatives_per_type"], seed, attempts, f"{tag}:{name}")
        questions = build_fitb(outfits, items_by_id, cfg["fitb_distractors"], seed, attempts, f"{tag}:{name}")
        fitb_examples = []
        for q_index, question in enumerate(questions):
            base = next(o for o in outfits if o["outfit_id"] == question["outfit_id"])
            for c_index, candidate in enumerate(question["candidates"]):
                slots = dict(base["slots"])
                slots[question["slot"]] = candidate
                fitb_examples.append({"outfit_id": base["outfit_id"], "question": q_index, "candidate": c_index, "slots": slots})
        evaluated[name] = {
            "outfits": outfits,
            "examples": examples,
            "rows": all_feature_rows(examples, items_by_id, full_scorer),
            "questions": questions,
            "fitb_examples": fitb_examples,
            "fitb_rows": all_feature_rows(fitb_examples, items_by_id, full_scorer),
        }
    return {
        "train_outfits": train_outfits,
        "train_examples": train_examples,
        "train_rows": train_rows,
        "tables": full_tables,
        "eval": evaluated,
    }
