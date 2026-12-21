"""Metrics with outfit-level bootstrap confidence intervals.

AUC uses average ranks, so tied scores count one half. FITB gives a question
1/k credit when the correct answer ties with k-1 other candidates for the top
score, so a model that returns a constant gets the chance rate, not 100%.
"""

from __future__ import annotations

from collections import defaultdict

import numpy as np
from scipy.stats import rankdata


def auc(labels, scores) -> float:
    labels = np.asarray(labels)
    scores = np.asarray(scores, dtype=np.float64)
    pos, neg = labels == 1, labels == 0
    n_pos, n_neg = int(pos.sum()), int(neg.sum())
    if n_pos == 0 or n_neg == 0:
        return float("nan")
    ranks = rankdata(scores)
    return float((ranks[pos].sum() - n_pos * (n_pos + 1) / 2) / (n_pos * n_neg))


def fitb_question_stats(scores, correct: int) -> tuple[float, float, float]:
    """(accuracy credit, reciprocal rank, NDCG) for one question; ties are
    resolved pessimistically for MRR/NDCG and fractionally for accuracy."""
    scores = np.asarray(scores, dtype=np.float64)
    top = scores.max()
    winners = np.flatnonzero(scores == top)
    credit = 1.0 / len(winners) if correct in winners else 0.0
    rank = int((scores > scores[correct]).sum() + (scores == scores[correct]).sum())  # worst tied position
    return credit, 1.0 / rank, 1.0 / np.log2(rank + 1)


def fitb_metrics(question_scores: list[np.ndarray], correct: list[int]) -> dict:
    stats = np.array([fitb_question_stats(s, c) for s, c in zip(question_scores, correct)]) if correct else np.zeros((0, 3))
    if len(stats) == 0:
        return {"fitb": float("nan"), "mrr": float("nan"), "ndcg": float("nan"), "questions": 0}
    return {"fitb": float(stats[:, 0].mean()), "mrr": float(stats[:, 1].mean()), "ndcg": float(stats[:, 2].mean()),
            "questions": int(len(stats))}


class OutfitBootstrap:
    """Resamples source outfits with replacement; every example or question
    derived from a sampled outfit comes along, so correlated examples are
    never treated as independent."""

    def __init__(self, outfit_ids, resamples: int, seed: int):
        self.ids = sorted(set(outfit_ids))
        self.position = {o: i for i, o in enumerate(self.ids)}
        rng = np.random.default_rng(seed)
        self.counts = np.stack([np.bincount(rng.integers(len(self.ids), size=len(self.ids)), minlength=len(self.ids))
                                for _ in range(resamples)]) if self.ids else np.zeros((0, 0))

    def weights(self, outfit_ids):
        index = np.array([self.position[o] for o in outfit_ids])
        return self.counts[:, index]  # [R, n]


def weighted_auc(labels, scores, weights) -> float:
    """AUC where each example carries a bootstrap weight; ties count one half.
    Vectorised over tie blocks of the sorted scores."""
    order = np.argsort(np.asarray(scores, dtype=np.float64), kind="mergesort")
    s = np.asarray(scores, dtype=np.float64)[order]
    y = np.asarray(labels)[order]
    w = np.asarray(weights, dtype=np.float64)[order]
    wp, wn = np.where(y == 1, w, 0.0), np.where(y == 0, w, 0.0)
    wp_total, wn_total = wp.sum(), wn.sum()
    if wp_total == 0 or wn_total == 0:
        return float("nan")
    _, block = np.unique(s, return_inverse=True)
    block_pos = np.bincount(block, weights=wp)
    block_neg = np.bincount(block, weights=wn)
    neg_below = np.concatenate([[0.0], np.cumsum(block_neg)[:-1]])
    return float((block_pos * (neg_below + 0.5 * block_neg)).sum() / (wp_total * wn_total))


def auc_with_ci(labels, scores, outfit_ids, boot: OutfitBootstrap | None) -> dict:
    point = auc(labels, scores)
    if boot is None:
        return {"value": point}
    samples = [weighted_auc(labels, scores, w) for w in boot.weights(outfit_ids)]
    samples = np.array([v for v in samples if np.isfinite(v)])
    return {"value": point, "ci95": [float(np.quantile(samples, 0.025)), float(np.quantile(samples, 0.975))]}


def fitb_with_ci(question_scores, correct, outfit_ids, boot: OutfitBootstrap | None) -> dict:
    base = fitb_metrics(question_scores, correct)
    if boot is None or not correct:
        return base
    credits = np.array([fitb_question_stats(s, c)[0] for s, c in zip(question_scores, correct)])
    w = boot.weights(outfit_ids)
    samples = (w * credits).sum(1) / np.clip(w.sum(1), 1e-9, None)
    base["fitb_ci95"] = [float(np.quantile(samples, 0.025)), float(np.quantile(samples, 0.975))]
    return base


def paired_auc_difference(labels, scores_a, scores_b, outfit_ids, boot: OutfitBootstrap) -> dict:
    diffs = np.array([weighted_auc(labels, scores_a, w) - weighted_auc(labels, scores_b, w) for w in boot.weights(outfit_ids)])
    return {"value": auc(labels, scores_a) - auc(labels, scores_b),
            "ci95": [float(np.quantile(diffs, 0.025)), float(np.quantile(diffs, 0.975))],
            "share_resamples_a_better": float((diffs > 0).mean())}


def paired_fitb_difference(qs_a, qs_b, correct, outfit_ids, boot: OutfitBootstrap) -> dict:
    ca = np.array([fitb_question_stats(s, c)[0] for s, c in zip(qs_a, correct)])
    cb = np.array([fitb_question_stats(s, c)[0] for s, c in zip(qs_b, correct)])
    w = boot.weights(outfit_ids)
    diffs = (w * (ca - cb)).sum(1) / np.clip(w.sum(1), 1e-9, None)
    return {"value": float(ca.mean() - cb.mean()), "ci95": [float(np.quantile(diffs, 0.025)), float(np.quantile(diffs, 0.975))],
            "share_resamples_a_better": float((diffs > 0).mean())}


def group_scores(examples, scores):
    """FITB candidates arrive as consecutive examples per question."""
    grouped = defaultdict(list)
    for example, score in zip(examples, scores):
        grouped[example.outfit_id].append((example, score))
    return grouped
