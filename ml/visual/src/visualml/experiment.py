"""One experiment protocol for every dataset.

1. Train each head type with several seeds on the training split
   (negatives redrawn per epoch from the training split).
2. Pick the head type by mean validation AUC; a simpler head wins when it is
   within `prefer_simpler_within_auc` of the best. Fusion weights are also
   picked on validation. The test split is scored only after that.
3. Report test metrics for every scorer on the SAME test examples and FITB
   questions, with outfit-level bootstrap intervals and paired differences.
4. Controls: a head that sees only slot tokens (embeddings zeroed) and a head
   trained with shuffled labels. If either comes close to the real head, the
   real head is exploiting a shortcut.
"""

from __future__ import annotations

import io
from dataclasses import dataclass, field
from typing import Callable

import numpy as np
import torch

from .evaluate import Standardizer, choose_fusion_weight, headline, measure_latency, metrics_for, score_all
from .metrics import OutfitBootstrap, auc, fitb_metrics, paired_auc_difference, paired_fitb_difference
from .sets import Batcher, Example, FitbQuestion, Item, Outfit, Pools
from .train import TrainData, score, train_head


@dataclass
class EvalSet:
    examples: list[Example]
    questions: list[FitbQuestion]


@dataclass
class ExperimentInput:
    name: str
    items: dict[str, Item]
    vectors: np.ndarray
    row_of: dict[str, int]
    slot_vocab: list[str]
    train_outfits: list[Outfit]
    forbidden: set
    val: EvalSet
    test: EvalSet
    baselines: dict[str, dict[str, tuple]] = field(default_factory=dict)  # name -> {"val": (ex, fitb), "test": (ex, fitb)}
    test_subsets: dict[str, set] = field(default_factory=dict)  # name -> outfit ids
    max_items: int = 5
    describe: Callable[[str], str] | None = None
    notes: dict = field(default_factory=dict)


def _restrict(evalset: EvalSet, scores, fitb_scores, keep: set):
    ex_idx = [i for i, e in enumerate(evalset.examples) if e.outfit_id in keep]
    q_idx = [i for i, q in enumerate(evalset.questions) if q.outfit_id in keep]
    return ([evalset.examples[i] for i in ex_idx], np.asarray(scores)[ex_idx],
            [evalset.questions[i] for i in q_idx], [fitb_scores[i] for i in q_idx])


def run_experiment(inp: ExperimentInput, cfg: dict, heads=("set_pool", "pairwise", "set_transformer"),
                   seeds=None, run_controls: bool = True, log=print) -> tuple[dict, dict]:
    head_cfg, neg_cfg = cfg["head"], cfg["negatives"]
    seeds = list(seeds if seeds is not None else head_cfg["seeds"])
    slot_of = {i: it.slot for i, it in inp.items.items()}
    batcher = Batcher(inp.vectors, inp.row_of, slot_of, inp.slot_vocab)
    pools = Pools(inp.items, inp.train_outfits)
    data = TrainData(batcher, inp.slot_vocab, inp.train_outfits, pools, inp.forbidden, inp.val.examples, inp.max_items)
    boot = OutfitBootstrap([e.outfit_id for e in inp.test.examples] + [q.outfit_id for q in inp.test.questions],
                           cfg["bootstrap_resamples"], cfg["seed"])

    def scorer_for(model, zero=False):
        return lambda tuples: score(model, batcher, tuples, inp.max_items, zero)

    trained: dict[str, list] = {}
    results: dict = {"experiment": inp.name, "notes": inp.notes, "embedding_dim": int(inp.vectors.shape[1]),
                     "train_outfits": len(inp.train_outfits), "val_examples": len(inp.val.examples),
                     "val_fitb_questions": len(inp.val.questions), "test_examples": len(inp.test.examples),
                     "test_fitb_questions": len(inp.test.questions), "heads": {}}
    log(f"[{inp.name}] training heads {heads} with seeds {seeds}")
    for head in heads:
        runs = []
        for seed in seeds:
            result = train_head(data, head, head_cfg, neg_cfg, seed, log=log)
            val_scores, val_fitb = score_all(scorer_for(result.model), inp.val.examples, inp.val.questions)
            val_fitb_value = fitb_metrics(val_fitb, [q.correct for q in inp.val.questions])["fitb"]
            runs.append((result, auc([e.label for e in inp.val.examples], val_scores), val_fitb_value))
        trained[head] = runs
        results["heads"][head] = {
            "parameters": runs[0][0].parameters,
            "val_auc_by_seed": [round(r[1], 4) for r in runs],
            "val_fitb_by_seed": [round(r[2], 4) for r in runs],
            "val_auc_mean": float(np.mean([r[1] for r in runs])),
            "val_fitb_mean": float(np.mean([r[2] for r in runs])),
            "best_epoch_by_seed": [r[0].best_epoch for r in runs],
            "train_seconds_by_seed": [round(r[0].seconds, 1) for r in runs],
        }

    # --- choice on validation only ------------------------------------------------
    best_auc = max(v["val_auc_mean"] for v in results["heads"].values())
    tolerance = cfg["selection"]["prefer_simpler_within_auc"]
    eligible = [h for h, v in results["heads"].items() if v["val_auc_mean"] >= best_auc - tolerance]
    order = cfg["selection"].get("complexity_order", list(results["heads"]))
    chosen = min(eligible, key=lambda h: (order.index(h) if h in order else len(order), results["heads"][h]["parameters"]))
    results["chosen_head"] = chosen
    results["selection_rule"] = (f"highest mean validation AUC; within {tolerance} of it the least complex head wins "
                                 f"(order {order}: per-outfit cost O(N), O(N^2), attention)")
    primary = trained[chosen][0][0].model
    log(f"[{inp.name}] chosen head: {chosen}")

    val_head = score_all(scorer_for(primary), inp.val.examples, inp.val.questions)
    fusion_choice = {}
    for name, baseline in inp.baselines.items():
        alpha, curve = choose_fusion_weight([e.label for e in inp.val.examples], val_head[0], baseline["val"][0])
        fusion_choice[name] = {"alpha_head": alpha, "val_auc_curve": [[a, round(v, 4)] for a, v in curve],
                               "std_head": Standardizer(val_head[0]), "std_base": Standardizer(baseline["val"][0])}

    # --- test, scored once ------------------------------------------------------
    test_scores: dict[str, tuple] = {}
    for head, runs in trained.items():
        for k, (result, _, _) in enumerate(runs):
            test_scores[f"{head}#seed{result.seed}"] = score_all(scorer_for(result.model), inp.test.examples, inp.test.questions)
    test_scores["head"] = test_scores[f"{chosen}#seed{seeds[0]}"]
    for name, baseline in inp.baselines.items():
        test_scores[f"baseline:{name}"] = baseline["test"]
        f = fusion_choice[name]
        fuse = lambda h, b: f["alpha_head"] * f["std_head"](h) + (1 - f["alpha_head"]) * f["std_base"](b)
        ex = fuse(test_scores["head"][0], baseline["test"][0])
        fb = [fuse(h, b) for h, b in zip(test_scores["head"][1], baseline["test"][1])]
        test_scores[f"fusion:{name}"] = (ex, fb)

    # Untrained reference: mean pairwise cosine similarity of the item embeddings.
    # Similar-looking items are not the same as items that go together; this
    # shows how far similarity alone gets.
    def cosine_scorer(tuples):
        out = np.empty(len(tuples))
        for k, items in enumerate(tuples):
            v = inp.vectors[[inp.row_of[i] for i in items]]
            sims = v @ v.T
            n = len(items)
            out[k] = (sims.sum() - np.trace(sims)) / (n * (n - 1)) if n > 1 else 0.0
        return out

    test_scores["reference:mean_pairwise_cosine"] = score_all(cosine_scorer, inp.test.examples, inp.test.questions)

    if run_controls:
        for control in ("category_only", "shuffled_labels"):
            result = train_head(data, chosen, head_cfg, neg_cfg, seeds[0], control=control, log=log)
            zero = control == "category_only"
            val_c = score_all(scorer_for(result.model, zero), inp.val.examples, inp.val.questions)
            test_scores[f"control:{control}"] = score_all(scorer_for(result.model, zero), inp.test.examples, inp.test.questions)
            results.setdefault("controls_val_auc", {})[control] = auc([e.label for e in inp.val.examples], val_c[0])

    test_reports = {}
    for name, (ex, fb) in test_scores.items():
        if "#seed" in name:
            continue
        test_reports[name] = metrics_for(inp.test.examples, np.asarray(ex), inp.test.questions, fb, boot)
    results["test"] = test_reports
    results["test_headline"] = {name: headline(r) for name, r in test_reports.items()}
    per_seed = {}
    for head in trained:
        values = [metrics_for(inp.test.examples, np.asarray(test_scores[f"{head}#seed{s}"][0]), inp.test.questions,
                              test_scores[f"{head}#seed{s}"][1]) for s in seeds]
        per_seed[head] = {"auc": [round(v["auc_all"]["value"], 4) for v in values],
                          "fitb": [round(v["fitb"]["fitb"], 4) for v in values]}
        per_seed[head]["auc_mean"] = float(np.mean(per_seed[head]["auc"]))
        per_seed[head]["auc_sd"] = float(np.std(per_seed[head]["auc"]))
        per_seed[head]["fitb_mean"] = float(np.mean(per_seed[head]["fitb"]))
    results["test_by_head_and_seed"] = per_seed
    results["fusion"] = {n: {"alpha_head": f["alpha_head"], "val_auc_curve": f["val_auc_curve"]} for n, f in fusion_choice.items()}

    labels = [e.label for e in inp.test.examples]
    ids = [e.outfit_id for e in inp.test.examples]
    q_ids = [q.outfit_id for q in inp.test.questions]
    correct = [q.correct for q in inp.test.questions]
    comparisons = {}
    for name in inp.baselines:
        base = test_scores[f"baseline:{name}"]
        for other in ("head", f"fusion:{name}"):
            comparisons[f"{other} vs baseline:{name}"] = {
                "auc": paired_auc_difference(labels, test_scores[other][0], base[0], ids, boot),
                "fitb": paired_fitb_difference(test_scores[other][1], base[1], correct, q_ids, boot),
            }
    results["paired_differences"] = comparisons

    subsets = {}
    for subset, keep in inp.test_subsets.items():
        subsets[subset] = {}
        for name in ["head"] + [f"baseline:{n}" for n in inp.baselines] + [f"fusion:{n}" for n in inp.baselines]:
            ex, ex_scores, qs, q_scores = _restrict(inp.test, test_scores[name][0], test_scores[name][1], keep)
            if ex:
                subsets[subset][name] = headline(metrics_for(ex, ex_scores, qs, q_scores))
        subsets[subset]["outfits"] = len(keep)
    results["test_subsets"] = subsets

    results["size_and_speed"] = head_size_and_speed(primary, batcher, inp)
    if inp.describe:
        results["qualitative"] = qualitative(inp, test_scores["head"][0])
    models = {"chosen": primary, "chosen_head": chosen, "batcher": batcher}
    return results, models


def head_size_and_speed(model, batcher: Batcher, inp: ExperimentInput) -> dict:
    buffer = io.BytesIO()
    torch.save(model.state_dict(), buffer)
    rng = np.random.default_rng(0)
    item_ids = sorted(set(inp.items) & set(inp.row_of))
    torch.set_num_threads(1)

    def run(n):
        tuples = [tuple(item_ids[j] for j in rng.integers(len(item_ids), size=4)) for _ in range(n)]
        score(model, batcher, tuples, inp.max_items)

    latency = measure_latency(run, sizes=(1, 100, 1000), repeats=10)
    torch.set_num_threads(2)
    return {"parameters": sum(p.numel() for p in model.parameters()), "state_dict_bytes_fp32": len(buffer.getvalue()),
            "cpu_threads": 1, "latency_ms_for_n_outfits_of_4_items": latency,
            "note": "head only; item embeddings come from the cache. Includes Python batching overhead."}


def qualitative(inp: ExperimentInput, scores, k: int = 5) -> dict:
    examples = inp.test.examples
    order = np.argsort(scores)
    describe = inp.describe

    def show(i):
        e = examples[i]
        return {"score": round(float(scores[i]), 3), "label": e.label, "kind": e.kind,
                "items": [f"{inp.items[x].slot}: {describe(x)}" for x in e.items]}

    positives = [i for i in order if examples[i].label == 1]
    negatives = [i for i in order if examples[i].label == 0]
    return {"highest_scoring_real_outfits": [show(i) for i in positives[::-1][:k]],
            "lowest_scoring_real_outfits": [show(i) for i in positives[:k]],
            "highest_scoring_negatives": [show(i) for i in negatives[::-1][:k]]}
