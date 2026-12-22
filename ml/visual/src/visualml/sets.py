"""Dataset-independent outfit sets, negatives and fill-in-the-blank questions.

An outfit is an ordered tuple of item ids. Each item has a slot (the category
token the model sees, e.g. 'tops') and a fine category (used for hard
negatives, e.g. 'denim jacket' or a Polyvore category_id).

Negatives are drawn from the SAME split only, so an evaluation outfit never
contains a training item that the split rules kept out. Every negative is
checked against all positive outfits of every split: a "negative" that equals
a real outfit is rejected.

Note on label noise: a randomly assembled outfit is not necessarily ugly.
random_all and one_swap negatives measure "is this the outfit a person
composed" rather than "is this outfit wearable". The same-fine-category swap
is the harder and more meaningful test.
"""

from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

NEGATIVE_KINDS = ("random_all", "one_swap", "one_swap_same_fine")


@dataclass(frozen=True)
class Item:
    item_id: str
    slot: str
    fine: str


@dataclass(frozen=True)
class Outfit:
    outfit_id: str
    items: tuple[str, ...]


@dataclass
class Example:
    outfit_id: str
    items: tuple[str, ...]
    label: int
    kind: str  # 'positive' or a NEGATIVE_KINDS member
    changed_slots: tuple[str, ...] = ()


@dataclass
class FitbQuestion:
    outfit_id: str
    context: tuple[str, ...]
    candidates: tuple[str, ...]
    correct: int
    blank_slot: str


@dataclass
class Pools:
    items: dict[str, Item]
    outfits: list[Outfit]
    by_slot: dict[str, list[str]] = field(default_factory=dict)
    by_fine: dict[tuple[str, str], list[str]] = field(default_factory=dict)

    def __post_init__(self):
        seen = set()
        for outfit in self.outfits:
            for item_id in outfit.items:
                if item_id in seen:
                    continue
                seen.add(item_id)
                item = self.items[item_id]
                self.by_slot.setdefault(item.slot, []).append(item_id)
                self.by_fine.setdefault((item.slot, item.fine), []).append(item_id)
        for table in (self.by_slot, self.by_fine):
            for key in table:
                table[key] = sorted(table[key])


def outfit_key(items) -> frozenset:
    return frozenset(items)


def _draw(rng, pool, exclude: set[str], attempts: int):
    if not pool:
        return None
    for _ in range(attempts):
        candidate = pool[int(rng.integers(len(pool)))]
        if candidate not in exclude:
            return candidate
    return None


def make_negative(kind: str, outfit: Outfit, pools: Pools, rng, attempts: int, forbidden: set[frozenset]):
    items = list(outfit.items)
    exclude = set(items)
    if kind == "random_all":
        new = []
        for item_id in items:
            choice = _draw(rng, pools.by_slot.get(pools.items[item_id].slot, []), exclude | set(new), attempts)
            if choice is None:
                return None
            new.append(choice)
        changed = tuple(pools.items[i].slot for i in items)
    else:
        position = int(rng.integers(len(items)))
        target = pools.items[items[position]]
        pool = pools.by_slot.get(target.slot, []) if kind == "one_swap" else pools.by_fine.get((target.slot, target.fine), [])
        choice = _draw(rng, pool, exclude, attempts)
        if choice is None:
            return None
        new = items.copy()
        new[position] = choice
        changed = (target.slot,)
    if outfit_key(new) in forbidden:
        return None
    return Example(outfit.outfit_id, tuple(new), 0, kind, changed)


def build_examples(outfits: list[Outfit], pools: Pools, kinds_counts: dict[str, int], seed: int,
                   attempts: int, forbidden: set[frozenset]) -> list[Example]:
    """One positive per outfit plus kinds_counts[kind] negatives of each kind."""
    rng = np.random.default_rng(seed)
    examples = []
    for outfit in outfits:
        examples.append(Example(outfit.outfit_id, outfit.items, 1, "positive"))
        for kind in NEGATIVE_KINDS:
            for _ in range(kinds_counts.get(kind, 0)):
                negative = None
                for _ in range(attempts):
                    negative = make_negative(kind, outfit, pools, rng, attempts, forbidden)
                    if negative is not None:
                        break
                if negative is not None:
                    examples.append(negative)
    return examples


def build_fitb(outfits: list[Outfit], pools: Pools, distractors: int, seed: int, attempts: int,
               same_fine: bool = False) -> list[FitbQuestion]:
    """Blank one item per outfit; distractors come from the same slot (or the
    same fine category when same_fine=True) in the same split. Questions whose
    pool is too small are skipped rather than padded."""
    rng = np.random.default_rng(seed)
    questions = []
    for outfit in outfits:
        position = int(rng.integers(len(outfit.items)))
        answer = outfit.items[position]
        target = pools.items[answer]
        pool = pools.by_fine.get((target.slot, target.fine), []) if same_fine else pools.by_slot.get(target.slot, [])
        exclude = set(outfit.items)
        chosen: list[str] = []
        for _ in range(distractors * attempts):
            if len(chosen) == distractors:
                break
            candidate = _draw(rng, pool, exclude | set(chosen), attempts)
            if candidate is None:
                break
            chosen.append(candidate)
        if len(chosen) < distractors:
            continue
        candidates = [answer] + chosen
        order = rng.permutation(len(candidates))
        candidates = [candidates[i] for i in order]
        context = tuple(i for k, i in enumerate(outfit.items) if k != position)
        questions.append(FitbQuestion(outfit.outfit_id, context, tuple(candidates), int(np.where(order == 0)[0][0]), target.slot))
    return questions


def fitb_as_examples(questions: list[FitbQuestion]) -> list[Example]:
    """Each candidate becomes one full outfit to score."""
    out = []
    for q in questions:
        for k, candidate in enumerate(q.candidates):
            out.append(Example(q.outfit_id, q.context + (candidate,), int(k == q.correct), "fitb_candidate", (q.blank_slot,)))
    return out


class Batcher:
    """Turns item-id tuples into padded arrays for the heads."""

    def __init__(self, vectors: np.ndarray, row_of: dict[str, int], slot_of: dict[str, str], slot_vocab: list[str]):
        self.vectors = vectors.astype(np.float32, copy=False)
        self.row_of = row_of
        self.slot_of = slot_of
        self.slot_index = {slot: i + 1 for i, slot in enumerate(slot_vocab)}  # 0 = padding
        self.dim = vectors.shape[1]

    def arrays(self, item_tuples: list[tuple[str, ...]], max_items: int | None = None):
        width = max_items or max(len(t) for t in item_tuples)
        n = len(item_tuples)
        x = np.zeros((n, width, self.dim), dtype=np.float32)
        c = np.zeros((n, width), dtype=np.int64)
        m = np.zeros((n, width), dtype=bool)
        for b, items in enumerate(item_tuples):
            for k, item_id in enumerate(items[:width]):
                x[b, k] = self.vectors[self.row_of[item_id]]
                c[b, k] = self.slot_index.get(self.slot_of[item_id], 0)
                m[b, k] = True
        return x, c, m
