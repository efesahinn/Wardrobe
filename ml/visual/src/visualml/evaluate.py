"""Evaluation of any scorer on a fixed set of examples and FITB questions.

A scorer is anything that maps a list of item tuples to scores, so the
metadata baseline, a visual head and a fusion of the two are measured on
exactly the same test examples.
"""

from __future__ import annotations

import time
from collections import defaultdict
from typing import Callable

import numpy as np

from .metrics import OutfitBootstrap, auc, auc_with_ci, fitb_metrics, fitb_with_ci
from .sets import Example, FitbQuestion, fitb_as_examples

Scorer = Callable[[list[tuple[str, ...]]], np.ndarray]


def split_fitb_scores(questions: list[FitbQuestion], flat_scores: np.ndarray) -> list[np.ndarray]:
    out, position = [], 0
    for q in questions:
        out.append(np.asarray(flat_scores[position : position + len(q.candidates)]))
        position += len(q.candidates)
    return out


def score_all(scorer: Scorer, examples: list[Example], questions: list[FitbQuestion]) -> tuple[np.ndarray, list[np.ndarray]]:
    example_scores = np.asarray(scorer([e.items for e in examples]), dtype=np.float64)
    fitb_flat = np.asarray(scorer([e.items for e in fitb_as_examples(questions)]), dtype=np.float64) if questions else np.zeros(0)
    return example_scores, split_fitb_scores(questions, fitb_flat)


def metrics_for(examples: list[Example], scores: np.ndarray, questions: list[FitbQuestion],
                fitb_scores: list[np.ndarray], boot: OutfitBootstrap | None = None) -> dict:
    labels = np.array([e.label for e in examples])
    ids = [e.outfit_id for e in examples]
    report = {"n_examples": len(examples), "n_positive": int(labels.sum()),
              "auc_all": auc_with_ci(labels, scores, ids, boot), "auc_by_negative": {}, "one_swap_auc_by_slot": {}}
    kinds = sorted({e.kind for e in examples if e.label == 0})
    positive = labels == 1
    for kind in kinds:
        keep = positive | np.array([e.kind == kind for e in examples])
        report["auc_by_negative"][kind] = auc_with_ci(labels[keep], scores[keep], [i for i, k in zip(ids, keep) if k], boot)
        report["auc_by_negative"][kind]["n_negative"] = int((~positive & keep).sum())
    slots = sorted({s for e in examples if e.kind in ("one_swap", "one_swap_same_fine") for s in e.changed_slots})
    for slot in slots:
        keep = positive | np.array([e.kind in ("one_swap", "one_swap_same_fine") and slot in e.changed_slots for e in examples])
        report["one_swap_auc_by_slot"][slot] = {"value": auc(labels[keep], scores[keep]), "n_negative": int((~positive & keep).sum())}
    correct = [q.correct for q in questions]
    report["fitb"] = fitb_with_ci(fitb_scores, correct, [q.outfit_id for q in questions], boot)
    by_slot = defaultdict(lambda: ([], []))
    for q, s in zip(questions, fitb_scores):
        by_slot[q.blank_slot][0].append(s)
        by_slot[q.blank_slot][1].append(q.correct)
    report["fitb_by_blank_slot"] = {slot: fitb_metrics(*v) for slot, v in sorted(by_slot.items())}
    if questions:
        report["fitb"]["chance"] = float(np.mean([1.0 / len(q.candidates) for q in questions]))
    return report


def headline(report: dict) -> dict:
    return {"auc": round(report["auc_all"]["value"], 4), "auc_ci95": [round(v, 4) for v in report["auc_all"].get("ci95", [])],
            "fitb": round(report["fitb"]["fitb"], 4), "fitb_ci95": [round(v, 4) for v in report["fitb"].get("fitb_ci95", [])],
            "mrr": round(report["fitb"]["mrr"], 4)}


class Standardizer:
    """z-scores a scorer's output with statistics from validation scores, so two
    scorers can be fused without looking at the test set."""

    def __init__(self, val_scores):
        self.mean = float(np.mean(val_scores))
        self.std = float(np.std(val_scores)) or 1.0

    def __call__(self, scores):
        return (np.asarray(scores, dtype=np.float64) - self.mean) / self.std


def choose_fusion_weight(val_labels, val_a, val_b, grid=None) -> tuple[float, list]:
    """alpha * z(a) + (1 - alpha) * z(b); alpha picked by validation AUC,
    ties broken toward 0.5 (equal weight)."""
    grid = grid if grid is not None else [round(x, 2) for x in np.linspace(0, 1, 11)]
    za, zb = Standardizer(val_a)(val_a), Standardizer(val_b)(val_b)
    results = [(alpha, auc(val_labels, alpha * za + (1 - alpha) * zb)) for alpha in grid]
    best = max(results, key=lambda r: (round(r[1], 4), -abs(r[0] - 0.5)))
    return best[0], results


def measure_latency(fn: Callable[[int], None], sizes=(1, 100, 1000), repeats: int = 20) -> dict:
    out = {}
    for n in sizes:
        fn(n)  # warm-up
        timings = []
        for _ in range(repeats):
            started = time.perf_counter()
            fn(n)
            timings.append((time.perf_counter() - started) * 1000)
        out[str(n)] = {"median_ms": round(float(np.median(timings)), 3), "p90_ms": round(float(np.quantile(timings, 0.9)), 3)}
    return out
