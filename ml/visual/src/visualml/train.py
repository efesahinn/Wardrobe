"""Deterministic CPU training of a compatibility head on cached embeddings.

Loss = class-balanced binary cross-entropy over the positive and its negatives
+ rank_loss_weight * softplus(score_negative - score_positive) for every
negative, which directly trains the ordering FITB measures.

Training negatives are re-drawn every epoch from the training split only, with
a seed derived from (seed, epoch), so a run is repeatable. Early stopping and
every model choice use the validation split; the test split is scored once,
after all choices are fixed.
"""

from __future__ import annotations

import copy
import time
from dataclasses import dataclass, field

import numpy as np
import torch
from torch import nn

from .metrics import auc
from .models import build_head, parameter_count
from .sets import Batcher, Example, Outfit, Pools, build_examples


@dataclass
class TrainData:
    batcher: Batcher
    slot_vocab: list[str]
    train_outfits: list[Outfit]
    train_pools: Pools
    forbidden: set
    val_examples: list[Example]
    max_items: int


@dataclass
class TrainResult:
    model: nn.Module
    head: str
    seed: int
    best_epoch: int
    best_val_auc: float
    history: list[dict] = field(default_factory=list)
    seconds: float = 0.0
    parameters: int = 0
    control: str | None = None


def score(model: nn.Module, batcher: Batcher, item_tuples, max_items: int, zero_embeddings: bool = False,
          chunk: int = 4096) -> np.ndarray:
    model.eval()
    out = []
    with torch.inference_mode():
        for start in range(0, len(item_tuples), chunk):
            x, c, m = batcher.arrays(item_tuples[start : start + chunk], max_items)
            if zero_embeddings:
                x[:] = 0.0
            out.append(model(torch.from_numpy(x), torch.from_numpy(c), torch.from_numpy(m)).numpy())
    return np.concatenate(out) if out else np.zeros(0, dtype=np.float32)


def _groups(examples: list[Example]) -> list[list[Example]]:
    groups, current = [], []
    for example in examples:
        if example.kind == "positive" and current:
            groups.append(current)
            current = []
        current.append(example)
    if current:
        groups.append(current)
    return groups


def train_head(data: TrainData, head: str, head_cfg: dict, neg_cfg: dict, seed: int,
               control: str | None = None, log=print) -> TrainResult:
    """control: None, 'category_only' (embeddings zeroed: only slot tokens are
    visible) or 'shuffled_labels' (the 'real' outfit inside each group is
    chosen at random, so nothing true can be learned)."""
    torch.manual_seed(seed)
    np.random.seed(seed)
    zero = control == "category_only"
    model = build_head(head, data.batcher.dim, len(data.slot_vocab), head_cfg)
    optimizer = torch.optim.AdamW(model.parameters(), lr=head_cfg["learning_rate"], weight_decay=head_cfg["weight_decay"])
    val_tuples = [e.items for e in data.val_examples]
    val_labels = [e.label for e in data.val_examples]
    best_state, best_auc, best_epoch, stale = None, -1.0, -1, 0
    history = []
    started = time.perf_counter()
    rng = np.random.default_rng(seed)
    mix = neg_cfg["train_mix"]
    for epoch in range(head_cfg["max_epochs"]):
        examples = build_examples(data.train_outfits, data.train_pools, mix, seed * 1000 + epoch,
                                  neg_cfg["max_attempts"], data.forbidden)
        groups = _groups(examples)
        order = rng.permutation(len(groups))
        model.train()
        losses = []
        per_batch = max(1, head_cfg["batch_size"] // (1 + sum(mix.values())))
        for start in range(0, len(order), per_batch):
            batch_groups = [groups[i] for i in order[start : start + per_batch]]
            flat, labels, positive_of = [], [], []
            for group in batch_groups:
                anchor = len(flat)
                if control == "shuffled_labels":
                    anchor += int(rng.integers(len(group)))
                for k, example in enumerate(group):
                    flat.append(example.items)
                    labels.append(1.0 if len(flat) - 1 == anchor else 0.0)
                    positive_of.append(anchor)
            x, c, m = data.batcher.arrays(flat, data.max_items)
            if zero:
                x[:] = 0.0
            logits = model(torch.from_numpy(x), torch.from_numpy(c), torch.from_numpy(m))
            y = torch.tensor(labels)
            n_pos = float(y.sum())
            pos_weight = torch.tensor((len(y) - n_pos) / max(n_pos, 1.0))
            loss = nn.functional.binary_cross_entropy_with_logits(logits, y, pos_weight=pos_weight)
            if head_cfg.get("rank_loss_weight", 0) > 0:
                anchors = torch.tensor(positive_of)
                negatives = y == 0
                margin = logits[negatives] - logits[anchors[negatives]]
                loss = loss + head_cfg["rank_loss_weight"] * nn.functional.softplus(margin).mean()
            optimizer.zero_grad()
            loss.backward()
            optimizer.step()
            losses.append(loss.item())
        val_auc = auc(val_labels, score(model, data.batcher, val_tuples, data.max_items, zero))
        history.append({"epoch": epoch, "train_loss": float(np.mean(losses)), "val_auc": val_auc})
        if val_auc > best_auc + 1e-4:
            best_auc, best_epoch, stale = val_auc, epoch, 0
            best_state = copy.deepcopy(model.state_dict())
        else:
            stale += 1
            if stale >= head_cfg["patience"]:
                break
    model.load_state_dict(best_state)
    model.eval()
    seconds = time.perf_counter() - started
    log(f"  {head:<16} seed={seed} control={control} best_epoch={best_epoch} val_auc={best_auc:.4f} ({seconds:.1f}s)")
    return TrainResult(model, head, seed, best_epoch, best_auc, history, seconds, parameter_count(model), control)
