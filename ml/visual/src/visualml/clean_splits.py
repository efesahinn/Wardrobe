"""Leakage-safe split manifests for the Polyvore disjoint variant.

Garment identity: two item rows are the same garment when they share
  (a) the Polyvore item id, (b) identical image bytes (SHA-256), or
  (c) a verified near-duplicate image: 64-bit difference hashes within
      `max_hamming` bits AND 16 x 16 thumbnails within `max_thumb_mae`
      AND embedding cosine >= `min_cosine`.
A difference-hash match that fails (b)/(c) verification is counted as a hash
collision, not a duplicate.

Rules, applied in order and all recorded:
1. App-shape projection (only outfits Wardrobe+ can generate).
2. Duplicate outfits (same set of garment identities) within a split: keep the
   first by set id.
3. Validation outfits sharing a garment identity with any training outfit are
   removed. Test outfits sharing one with training or validation are removed.
4. Minority re-split: Polyvore has very few menswear / mixed / neutral
   outfits, and the official validation split has almost none. Half of the
   clean test outfits of those segments (deterministic by SHA-256 of the set
   id) move to validation, so minority performance can be used for model
   selection; test outfits that share a garment with a moved outfit are then
   removed. This happens before any model is evaluated.
5. Training keeps every app-shape outfit except within-split duplicates.

Removed test outfits that only failed rule 3 are kept in a separate
"seen-garment" list, to measure how much leakage would inflate results.
"""

from __future__ import annotations

import hashlib
import json
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np


class UnionFind:
    def __init__(self, n: int):
        self.parent = np.arange(n)

    def find(self, x: int) -> int:
        root = x
        while self.parent[root] != root:
            root = self.parent[root]
        while self.parent[x] != root:
            self.parent[x], x = root, self.parent[x]
        return int(root)

    def union(self, a: int, b: int) -> None:
        ra, rb = self.find(a), self.find(b)
        if ra != rb:
            self.parent[max(ra, rb)] = min(ra, rb)


_POP8 = np.array([bin(v).count("1") for v in range(256)], dtype=np.int64)


def popcount64(x: np.ndarray) -> np.ndarray:
    x = np.asarray(x, dtype=np.uint64)
    if hasattr(np, "bitwise_count"):
        return np.bitwise_count(x).astype(np.int64)
    bytes_view = x[..., None].view(np.uint8)
    return _POP8[bytes_view].sum(-1)


def candidate_pairs(dhash: np.ndarray, max_hamming: int, max_bucket: int = 400) -> set[tuple[int, int]]:
    """Pairs within max_hamming bits, via the pigeonhole principle on
    max_hamming + 1 bands of the hash."""
    bands = max_hamming + 1
    widths = [64 // bands + (1 if b < 64 % bands else 0) for b in range(bands)]
    pairs: set[tuple[int, int]] = set()
    start = 0
    oversized = 0
    for width in widths:
        mask = np.uint64((1 << width) - 1)
        keys = (dhash >> np.uint64(start)) & mask
        start += width
        buckets: dict[int, list[int]] = defaultdict(list)
        for index, key in enumerate(keys.tolist()):
            buckets[key].append(index)
        for members in buckets.values():
            if len(members) < 2:
                continue
            if len(members) > max_bucket:
                oversized += 1
                members = members[:max_bucket]
            m = np.array(members)
            ham = popcount64(dhash[m][:, None] ^ dhash[m][None, :])
            ii, jj = np.where(np.triu(ham <= max_hamming, k=1))
            pairs.update(zip(m[ii].tolist(), m[jj].tolist()))
    return pairs


def garment_groups(ids, sha, dhash, thumbs, vectors, cfg: dict):
    """Returns (group id per row, statistics, verified pair list for inspection)."""
    n = len(ids)
    uf = UnionFind(n)
    first_by_id, first_by_sha = {}, {}
    same_id = same_sha = 0
    for row, (item_id, digest) in enumerate(zip(ids, sha)):
        if item_id in first_by_id:
            uf.union(first_by_id[item_id], row)
            same_id += 1
        else:
            first_by_id[item_id] = row
        if digest in first_by_sha:
            uf.union(first_by_sha[digest], row)
            same_sha += 1
        else:
            first_by_sha[digest] = row
    pairs = candidate_pairs(dhash, cfg["max_hamming"])
    stats = Counter()
    examples = {"near_duplicate": [], "collision": []}
    thumbs = thumbs.astype(np.int16)
    for a, b in sorted(pairs):
        if ids[a] == ids[b] or sha[a] == sha[b]:
            stats["hash_match_already_same_id_or_bytes"] += 1
            continue
        mae = float(np.abs(thumbs[a] - thumbs[b]).mean())
        cosine = float(vectors[a] @ vectors[b])
        exact_hash = bool(dhash[a] == dhash[b])
        if mae <= cfg["max_thumb_mae"] and cosine >= cfg["min_cosine"]:
            uf.union(a, b)
            stats["near_duplicate_verified"] += 1
            if len(examples["near_duplicate"]) < 400:
                examples["near_duplicate"].append((ids[a], ids[b], round(mae, 2), round(cosine, 4)))
        else:
            stats["hash_collision_exact" if exact_hash else "hash_candidate_rejected"] += 1
            if exact_hash and len(examples["collision"]) < 400:
                examples["collision"].append((ids[a], ids[b], round(mae, 2), round(cosine, 4)))
    groups = np.array([uf.find(i) for i in range(n)])
    stats.update(rows=n, rows_sharing_an_item_id=same_id, rows_with_identical_bytes=same_sha,
                 garment_identities=int(len(set(groups.tolist()))), candidate_pairs=len(pairs))
    return groups, dict(stats), examples


def stable_key(text: str) -> str:
    return hashlib.sha256(text.encode()).hexdigest()


def build_manifest(outfits: dict[str, list], group_of_item: dict[str, dict[str, int]], segments: dict[str, dict],
                   minority=("menswear", "mixed", "neutral"), move_fraction: float = 0.5) -> dict:
    """outfits: split -> list of (set_id, items). group_of_item: split -> item_id -> garment group."""
    excluded: dict[str, str] = {}
    kept: dict[str, list] = {}
    for split in ("train", "valid", "test"):
        seen, rows = set(), []
        for set_id, items in sorted(outfits[split], key=lambda o: o[0]):
            key = frozenset(group_of_item[split][i] for i in items)
            if key in seen:
                excluded[set_id] = f"{split}: duplicate outfit (same garments) within split"
                continue
            seen.add(key)
            rows.append((set_id, items))
        kept[split] = rows

    def groups_of(split, items):
        return {group_of_item[split][i] for i in items}

    train_groups = set().union(*(groups_of("train", items) for _, items in kept["train"])) if kept["train"] else set()
    train_keys = {frozenset(groups_of("train", items)) for _, items in kept["train"]}
    seen_garment_test = []
    clean = {"train": kept["train"]}
    rows = []
    for set_id, items in kept["valid"]:
        g = groups_of("valid", items)
        if frozenset(g) in train_keys:
            excluded[set_id] = "valid: same outfit as a training outfit"
        elif g & train_groups:
            excluded[set_id] = "valid: shares a garment (id, identical image or near-duplicate) with training"
        else:
            rows.append((set_id, items))
    clean["valid"] = rows
    valid_groups = set().union(*(groups_of("valid", items) for _, items in rows)) if rows else set()
    rows = []
    for set_id, items in kept["test"]:
        g = groups_of("test", items)
        if g & train_groups:
            excluded[set_id] = "test: shares a garment with training"
            seen_garment_test.append(set_id)
        elif g & valid_groups:
            excluded[set_id] = "test: shares a garment with validation"
        else:
            rows.append((set_id, items))
    # minority re-split
    candidates = [r for r in rows if segments[r[0]]["segment"] in minority]
    ordered = sorted(candidates, key=lambda r: stable_key(r[0]))
    moved = {r[0] for k, r in enumerate(ordered) if k % int(round(1 / move_fraction)) == 0}
    moved_groups = set().union(*(groups_of("test", items) for set_id, items in rows if set_id in moved)) if moved else set()
    test_rows, moved_rows = [], []
    for set_id, items in rows:
        if set_id in moved:
            moved_rows.append((set_id, items))
        elif groups_of("test", items) & moved_groups:
            excluded[set_id] = "test: shares a garment with a minority outfit moved to validation"
        else:
            test_rows.append((set_id, items))
    clean["valid"] = clean["valid"] + moved_rows
    clean["test"] = test_rows
    return {"splits": {s: [r[0] for r in v] for s, v in clean.items()},
            "moved_from_test_to_valid": sorted(moved),
            "seen_garment_test": sorted(seen_garment_test),
            "excluded": dict(sorted(excluded.items())),
            "exclusion_counts": dict(Counter(excluded.values()))}


def manifest_digest(manifest: dict) -> str:
    payload = json.dumps(manifest["splits"], sort_keys=True).encode()
    return hashlib.sha256(payload).hexdigest()


def write_manifest(path: Path, manifest: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    manifest = dict(manifest, splits_sha256=manifest_digest(manifest))
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump(manifest, handle, indent=1, sort_keys=False)
        handle.write("\n")
