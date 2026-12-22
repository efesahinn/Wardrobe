"""v3 training: feature store, losses, segment-aware sampling, validation metrics.

Losses (chosen on validation, never on test):
* bce       class-balanced binary cross-entropy (positive vs its negatives)
* rank      softplus(score_negative - score_positive), every negative vs its positive
* combined  bce + 0.5 * rank (the v1 default)
* listwise  softmax cross-entropy over each group [positive, negatives...]:
            an outfit-level contrastive objective with in-group negatives

Sampling per epoch (WeightedRandomSampler equivalent, by outfit):
* natural   every training outfit once, in random order
* balanced  equal total weight per styling-segment group, drawn with replacement
* moderate  weight proportional to 1 / sqrt(group size): the minority is
            upweighted without being repeated dozens of times
"""

from __future__ import annotations

import copy
import time
from dataclasses import dataclass, field

import numpy as np
import torch
from torch import nn

from .metrics import auc, fitb_metrics
from .models_v3 import CompatV3
from .sets import Example, FitbQuestion, fitb_as_examples
from .swaps import SwapPools, make_swap

SLOTS = ["tops", "bottoms", "dresses", "outerwear", "shoes"]


@dataclass
class Store:
    ids: list[str]
    emb: np.ndarray
    color: np.ndarray
    color_mean: np.ndarray
    color_std: np.ndarray
    fine: np.ndarray
    cword: np.ndarray
    slot: np.ndarray
    n_fine: int
    n_cword: int
    row: dict = field(default_factory=dict)

    def __post_init__(self):
        self.row = {i: k for k, i in enumerate(self.ids)}
        self.colz = ((self.color - self.color_mean) / self.color_std).astype(np.float32)

    def with_embeddings(self, emb: np.ndarray) -> "Store":
        clone = copy.copy(self)
        clone.emb = emb
        return clone

    def batch(self, tuples, max_items: int = 4, zero: bool = False) -> dict:
        idx = np.full((len(tuples), max_items), -1, dtype=np.int64)
        for b, items in enumerate(tuples):
            idx[b, : len(items)] = [self.row[i] for i in items]
        mask = idx >= 0
        safe = np.where(mask, idx, 0)
        out = {"mask": torch.from_numpy(mask), "slot": torch.from_numpy(np.where(mask, self.slot[safe], 0)),
               "emb": torch.from_numpy(self.emb[safe] * mask[..., None]),
               "colz": torch.from_numpy(self.colz[safe] * mask[..., None]),
               "colraw": torch.from_numpy(self.color[safe] * mask[..., None]),
               "fine": torch.from_numpy(np.where(mask, self.fine[safe], 0)),
               "cword": torch.from_numpy(np.where(mask, self.cword[safe], 0))}
        if zero:  # slot-only control: every garment looks the same
            for key in ("emb", "colz", "colraw"):
                out[key] = torch.zeros_like(out[key])
            out["fine"] = torch.zeros_like(out["fine"])
            out["cword"] = torch.zeros_like(out["cword"])
        return out


def score(model, store: Store, tuples, zero: bool = False, chunk: int = 4096) -> np.ndarray:
    model.eval()
    out = []
    with torch.inference_mode():
        for s in range(0, len(tuples), chunk):
            out.append(model(store.batch(tuples[s : s + chunk], zero=zero)).numpy())
    return np.concatenate(out) if out else np.zeros(0)


def sampling_weights(outfit_ids, group_of: dict[str, str], strategy: str) -> np.ndarray | None:
    if strategy == "natural":
        return None
    groups = np.array([group_of[o] for o in outfit_ids])
    sizes = {g: int((groups == g).sum()) for g in set(groups.tolist())}
    if strategy == "balanced":
        w = np.array([1.0 / sizes[g] for g in groups])
    elif strategy == "moderate":
        w = np.array([1.0 / np.sqrt(sizes[g]) for g in groups])
    else:
        raise ValueError(strategy)
    return w / w.sum()


def loss_fn(kind: str, logits: torch.Tensor, labels: torch.Tensor, anchor: torch.Tensor, groups: list[tuple[int, int]]):
    neg = labels == 0
    n_pos = labels.sum()
    bce = nn.functional.binary_cross_entropy_with_logits(logits, labels, pos_weight=(len(labels) - n_pos) / n_pos.clamp(min=1))
    rank = nn.functional.softplus(logits[neg] - logits[anchor[neg]]).mean()
    if kind == "bce":
        return bce
    if kind == "rank":
        return rank
    if kind == "combined":
        return bce + 0.5 * rank
    if kind == "listwise":
        width = max(b - a for a, b in groups)
        padded = torch.full((len(groups), width), -1e4)
        targets = torch.zeros(len(groups), dtype=torch.long)
        for g, (a, b) in enumerate(groups):
            padded[g, : b - a] = logits[a:b]
            targets[g] = int(torch.nonzero(labels[a:b])[0]) if labels[a:b].sum() > 0 else 0
        return nn.functional.cross_entropy(padded, targets)
    raise ValueError(kind)


@dataclass
class RunConfig:
    head: str = "set_pool"
    use_emb: bool = True
    use_color: bool = False
    use_meta: bool = False
    loss: str = "combined"
    sampling: str = "natural"
    train_mix: dict = field(default_factory=lambda: {"random_all": 1, "one_swap": 1, "same_fine": 1, "color_changed": 1})
    d: int = 256
    dropout: float = 0.1
    lr: float = 3e-4
    weight_decay: float = 0.01
    batch_groups: int = 64
    max_epochs: int = 25
    patience: int = 4
    seed: int = 0
    control: str | None = None  # 'slot_only' | 'shuffled_labels'
    embeddings: str = "image"  # 'image' | 'text'

    def name(self) -> str:
        feats = "+".join(f for f, on in (("emb", self.use_emb), ("color", self.use_color), ("meta", self.use_meta)) if on)
        mix = "+".join(f"{k}{v}" for k, v in sorted(self.train_mix.items()))
        extra = f"|{self.control}" if self.control else ""
        return f"{self.embeddings}:{self.head}|{feats}|{self.loss}|{self.sampling}|{mix}|s{self.seed}{extra}"


def train_run(cfg: RunConfig, store: Store, train_outfits, pools: SwapPools, forbidden: set, group_of: dict,
              val_eval, log=print):
    """val_eval(model) -> (selection value, metrics dict). Returns model, history."""
    torch.manual_seed(cfg.seed)
    rng = np.random.default_rng(cfg.seed)
    model = CompatV3(cfg.head, store.emb.shape[1], len(SLOTS), store.n_fine, store.n_cword, cfg.use_emb, cfg.use_color,
                     cfg.use_meta, store.color.shape[1], cfg.d, cfg.dropout)
    optimizer = torch.optim.AdamW(model.parameters(), lr=cfg.lr, weight_decay=cfg.weight_decay)
    ids = [o for o, _ in train_outfits]
    weights = sampling_weights(ids, group_of, cfg.sampling)
    zero = cfg.control == "slot_only"
    best, best_state, best_epoch, stale, history = -1e9, None, -1, 0, []
    started = time.time()
    for epoch in range(cfg.max_epochs):
        order = rng.permutation(len(ids)) if weights is None else rng.choice(len(ids), size=len(ids), p=weights)
        model.train()
        losses = []
        for s in range(0, len(order), cfg.batch_groups):
            flat, labels, anchor, groups = [], [], [], []
            for o in order[s : s + cfg.batch_groups]:
                outfit_id, items = train_outfits[o]
                group = [tuple(items)]
                for kind, count in cfg.train_mix.items():
                    for _ in range(count):
                        swap = make_swap(kind, outfit_id, tuple(items), pools, rng, forbidden)
                        if swap is not None:
                            group.append(swap.items)
                if len(group) < 2:
                    continue
                start = len(flat)
                pos = start + (int(rng.integers(len(group))) if cfg.control == "shuffled_labels" else 0)
                for k, t in enumerate(group):
                    flat.append(t)
                    labels.append(1.0 if start + k == pos else 0.0)
                    anchor.append(pos)
                groups.append((start, len(flat)))
            if not groups:
                continue
            logits = model(store.batch(flat, zero=zero))
            loss = loss_fn(cfg.loss, logits, torch.tensor(labels), torch.tensor(anchor), groups)
            optimizer.zero_grad()
            loss.backward()
            optimizer.step()
            losses.append(loss.item())
        value, metrics = val_eval(model)
        history.append({"epoch": epoch, "loss": float(np.mean(losses)), "val_selection": value, **metrics})
        if value > best + 1e-4:
            best, best_epoch, stale = value, epoch, 0
            best_state = copy.deepcopy(model.state_dict())
        else:
            stale += 1
            if stale >= cfg.patience:
                break
    model.load_state_dict(best_state)
    model.eval()
    log(f"  {cfg.name():<90} best_epoch={best_epoch} val_sel={best:.4f} ({time.time() - started:.0f}s)")
    return model, {"best_epoch": best_epoch, "best_val_selection": best, "seconds": round(time.time() - started, 1),
                   "history": history, "parameters": sum(p.numel() for p in model.parameters())}


# ------------------------------------------------------------------ evaluation helpers
def eval_scores(scorer, examples: list[Example], fitb_sets: dict[str, list[FitbQuestion]]):
    ex = np.asarray(scorer([e.items for e in examples]), dtype=float)
    fitb = {}
    for name, qs in fitb_sets.items():
        flat = np.asarray(scorer([e.items for e in fitb_as_examples(qs)]), dtype=float) if qs else np.zeros(0)
        out, p = [], 0
        for q in qs:
            out.append(flat[p : p + len(q.candidates)])
            p += len(q.candidates)
        fitb[name] = out
    return ex, fitb


def gain(value: float, chance: float) -> float:
    return (value - chance) / (1 - chance)


def summary_metrics(examples, ex_scores, fitb_sets, fitb_scores, keep: set | None = None) -> dict:
    """AUC per negative kind and FITB per question set, optionally restricted to outfits in `keep`."""
    labels = np.array([e.label for e in examples])
    sel = np.array([keep is None or e.outfit_id in keep for e in examples])
    out = {}
    positive = (labels == 1) & sel
    negatives = (labels == 0) & sel
    out["auc_all"] = auc(labels[positive | negatives], ex_scores[positive | negatives]) if negatives.any() and positive.any() else float("nan")
    for kind in sorted({e.kind for e in examples if e.label == 0}):
        k = np.array([e.kind == kind for e in examples]) & sel
        out[f"auc_{kind}"] = auc(labels[positive | k], ex_scores[positive | k]) if k.any() and positive.any() else float("nan")
        out[f"n_{kind}"] = int(k.sum())
    out["n_positive"] = int(positive.sum())
    for name, qs in fitb_sets.items():
        idx = [i for i, q in enumerate(qs) if keep is None or q.outfit_id in keep]
        m = fitb_metrics([fitb_scores[name][i] for i in idx], [qs[i].correct for i in idx])
        out[f"fitb_{name}"] = m["fitb"]
        out[f"mrr_{name}"] = m["mrr"]
        out[f"ndcg_{name}"] = m["ndcg"]
        out[f"n_fitb_{name}"] = m["questions"]
    return out


SELECTION_COMPONENTS = ("fitb_slot", "fitb_fine", "fitb_color", "auc_all", "auc_same_fine", "auc_color_changed", "auc_type_swap")


def selection_value(overall: dict, minority: dict) -> float:
    """Pre-registered validation criterion: the mean gain over chance of seven
    overall components plus FITB on the minority segments (equal weight)."""
    parts = []
    for name in SELECTION_COMPONENTS:
        v = overall[name]
        parts.append(gain(v, 0.25) if name.startswith("fitb") else gain(v, 0.5))
    parts.append(gain(minority["fitb_slot"], 0.25))
    return float(np.mean(parts))
