"""Leakage-aware train/val/test split.

* Every outfit belongs to exactly one split.
* Outfits that share any source item ID are linked (union-find) and the
  whole linked group goes to one split, so no item ID crosses splits.
* Exact and near-duplicate outfits were already removed in preprocessing.
* Groups are shuffled with a fixed seed and assigned per gender subset, so
  women's and men's outfits are represented in every split.

A stricter "title-disjoint" view is also produced: the test outfits whose
projected items have no normalized title in common with any training item.
FashionStylist reuses generic titles ("long-sleeve top") so a fully
title-disjoint split is not feasible (see dataset_audit.md); this subset is
reported as the conservative evaluation instead.
"""

from __future__ import annotations

import random
from collections import defaultdict


class _UnionFind:
    def __init__(self) -> None:
        self.parent: dict[str, str] = {}

    def find(self, key: str) -> str:
        self.parent.setdefault(key, key)
        while self.parent[key] != key:
            self.parent[key] = self.parent[self.parent[key]]
            key = self.parent[key]
        return key

    def union(self, a: str, b: str) -> None:
        root_a, root_b = self.find(a), self.find(b)
        if root_a != root_b:
            self.parent[max(root_a, root_b)] = min(root_a, root_b)


def link_groups(outfits: list[dict]) -> dict[str, str]:
    """outfit_id -> group id (the smallest outfit_id in its linked group)."""
    uf = _UnionFind()
    owner: dict[str, str] = {}
    for outfit in outfits:
        uf.find(outfit["outfit_id"])
        for item_id in outfit["source_item_ids"]:
            if item_id in owner:
                uf.union(owner[item_id], outfit["outfit_id"])
            else:
                owner[item_id] = outfit["outfit_id"]
    return {outfit["outfit_id"]: uf.find(outfit["outfit_id"]) for outfit in outfits}


def assign_splits(outfits: list[dict], fractions: dict[str, float], seed: int) -> dict[str, str]:
    """outfit_id -> 'train' | 'val' | 'test'."""
    group_of = link_groups(outfits)
    rng = random.Random(seed)
    result: dict[str, str] = {}
    members: dict[str, list[dict]] = defaultdict(list)
    for outfit in outfits:
        members[group_of[outfit["outfit_id"]]].append(outfit)
    # A linked group is stratified by the subset of its first outfit (input
    # order), so a group that spans subsets is still assigned to one split.
    by_subset: dict[str, dict[str, list[str]]] = defaultdict(dict)
    for group, group_outfits in members.items():
        by_subset[group_outfits[0]["subset"]][group] = [o["outfit_id"] for o in group_outfits]
    for subset in sorted(by_subset):
        groups = sorted(by_subset[subset].values(), key=lambda ids: ids[0])
        rng.shuffle(groups)
        total = sum(len(ids) for ids in groups)
        targets = {"test": fractions["test"] * total, "val": fractions["val"] * total}
        counts = {"test": 0, "val": 0}
        for ids in groups:
            if counts["test"] + len(ids) <= targets["test"] + 0.5:
                split = "test"
            elif counts["val"] + len(ids) <= targets["val"] + 0.5:
                split = "val"
            else:
                split = "train"
            if split in counts:
                counts[split] += len(ids)
            for outfit_id in ids:
                result[outfit_id] = split
    return result


def kfold_groups(outfit_ids: list[str], group_of: dict[str, str], folds: int, seed: int) -> dict[str, int]:
    """Group-aware fold assignment used for out-of-fold tables and CV."""
    groups = sorted({group_of[o] for o in outfit_ids})
    members: dict[str, list[str]] = defaultdict(list)
    for outfit_id in outfit_ids:
        members[group_of[outfit_id]].append(outfit_id)
    rng = random.Random(seed)
    rng.shuffle(groups)
    groups.sort(key=lambda g: -len(members[g]))  # stable: big groups first, shuffled ties
    loads = [0] * folds
    fold_of: dict[str, int] = {}
    for group in groups:
        fold = min(range(folds), key=lambda f: (loads[f], f))
        loads[fold] += len(members[group])
        for outfit_id in members[group]:
            fold_of[outfit_id] = fold
    return fold_of


def leakage_audit(outfits: list[dict], split_of: dict[str, str], items_by_id: dict) -> dict:
    item_splits: dict[str, set] = defaultdict(set)
    title_splits: dict[str, set] = defaultdict(set)
    for outfit in outfits:
        split = split_of[outfit["outfit_id"]]
        for item_id in outfit["source_item_ids"]:
            item_splits[item_id].add(split)
            title_splits[items_by_id[item_id]["title_key"]].add(split)
    shared_ids = sorted(i for i, s in item_splits.items() if len(s) > 1)
    shared_titles = sum(1 for s in title_splits.values() if len(s) > 1)
    train_titles = {items_by_id[i]["title_key"] for o in outfits if split_of[o["outfit_id"]] == "train" for i in o["source_item_ids"]}
    title_novel_test = [
        o["outfit_id"]
        for o in outfits
        if split_of[o["outfit_id"]] == "test" and not any(items_by_id[i]["title_key"] in train_titles for i in o["slots"].values())
    ]
    group_of = link_groups(outfits)
    group_sizes = defaultdict(int)
    for g in group_of.values():
        group_sizes[g] += 1
    return {
        "item_ids_shared_between_splits": len(shared_ids),
        "normalized_titles_shared_between_splits": shared_titles,
        "linked_groups": len(group_sizes),
        "largest_linked_group": max(group_sizes.values()),
        "outfits_in_multi_outfit_groups": sum(n for n in group_sizes.values() if n > 1),
        "title_novel_test_outfits": title_novel_test,
    }
