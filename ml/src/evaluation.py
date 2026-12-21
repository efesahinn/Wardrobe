"""Metrics, outfit-level bootstrap confidence intervals and breakdowns.

Compatibility AUC: real outfits (label 1) vs. negatives (label 0).
Pick-the-missing-item (FITB): for one slot of a real outfit, the real item
plus 3 same-category distractors; the scorer must rank the real item first.
Ties at the top score get fractional credit 1 / (number tied), i.e. the
expected accuracy under random tie-breaking, so a constant scorer gets 25%.

Bootstrap: outfits are resampled with replacement; every row derived from
an outfit (its negatives, its FITB questions) carries that outfit's
multiplicity as a weight. Paired differences use the same resamples.
"""

from __future__ import annotations

import numpy as np
from sklearn.metrics import roc_auc_score


def auc(labels, scores, weights=None) -> float:
    labels = np.asarray(labels)
    if labels.min() == labels.max():
        return float("nan")
    return float(roc_auc_score(labels, np.asarray(scores, dtype=float), sample_weight=weights))


def fitb_credit(candidate_scores: list[float], answer_index: int = 0) -> float:
    best = max(candidate_scores)
    tied = [i for i, s in enumerate(candidate_scores) if s == best]
    return 1.0 / len(tied) if answer_index in tied else 0.0


class OutfitBootstrap:
    def __init__(self, outfit_ids: list[str], resamples: int, seed: int) -> None:
        self.outfits = sorted(set(outfit_ids))
        self.index = {o: i for i, o in enumerate(self.outfits)}
        rng = np.random.default_rng(seed)
        n = len(self.outfits)
        draws = rng.integers(0, n, size=(resamples, n))
        self.counts = np.stack([np.bincount(row, minlength=n) for row in draws])  # resamples x n

    def row_weights(self, row_outfits: list[str]) -> np.ndarray:
        idx = np.array([self.index[o] for o in row_outfits])
        return self.counts[:, idx]  # resamples x rows


def summarize(values: np.ndarray) -> dict:
    values = values[~np.isnan(values)]
    if values.size == 0:
        return {"low": float("nan"), "high": float("nan")}
    return {"low": float(np.percentile(values, 2.5)), "high": float(np.percentile(values, 97.5))}


def weighted_auc_batch(labels, scores, weights: np.ndarray) -> np.ndarray:
    """Exact tie-aware AUC for many weight vectors at once (one per row of
    `weights`); equals sklearn's roc_auc_score with sample_weight."""
    labels = np.asarray(labels)
    scores = np.asarray(scores, dtype=float)
    _, group = np.unique(scores, return_inverse=True)
    onehot = np.zeros((scores.size, group.max() + 1))
    onehot[np.arange(scores.size), group] = 1.0
    pos = (weights * (labels == 1)) @ onehot  # resamples x groups (ascending score)
    neg = (weights * (labels == 0)) @ onehot
    below = np.cumsum(neg, axis=1) - neg
    numerator = (pos * (below + 0.5 * neg)).sum(axis=1)
    denominator = pos.sum(axis=1) * neg.sum(axis=1)
    with np.errstate(invalid="ignore", divide="ignore"):
        return np.where(denominator > 0, numerator / denominator, np.nan)


def auc_with_ci(labels, scores, row_outfits, boot: OutfitBootstrap) -> dict:
    point = auc(labels, scores)
    weights = boot.row_weights(row_outfits)
    samples = weighted_auc_batch(labels, scores, weights)
    return {"value": point, **summarize(samples), "samples": samples}


def fitb_with_ci(credits, question_outfits, boot: OutfitBootstrap) -> dict:
    credits = np.asarray(credits, dtype=float)
    point = float(credits.mean()) if credits.size else float("nan")
    weights = boot.row_weights(question_outfits)
    totals = weights.sum(axis=1)
    samples = np.where(totals > 0, (weights * credits).sum(axis=1) / np.maximum(totals, 1), np.nan)
    return {"value": point, **summarize(samples), "samples": samples}


def paired_difference(a: dict, b: dict) -> dict:
    diff = a["samples"] - b["samples"]
    return {"value": a["value"] - b["value"], **summarize(diff), "p_a_not_better": float(np.mean(diff[~np.isnan(diff)] <= 0))}


def strip_samples(result):
    if isinstance(result, dict):
        return {k: strip_samples(v) for k, v in result.items() if k != "samples"}
    if isinstance(result, list):
        return [strip_samples(v) for v in result]
    return result
