"""Negative examples and pick-the-missing-item (Quick Swap) questions.

Replacements are always drawn from the SAME split, the SAME gender subset
and the SAME Wardrobe+ category, so a shoe is only ever replaced by a shoe
(no trivial negatives). A replacement must also differ from the original
item in at least one normalized attribute (color, style or subtype);
otherwise the "negative" would be indistinguishable from the real outfit
for a metadata-only model. A negative whose full signature equals any real
outfit in that split is discarded.

Negative types
  random_all  every slot replaced at random
  one_swap    a single random slot replaced at random
  hard_style  a single slot replaced by an item whose (known) style differs
              from the outfit's dominant style and from the original item

Random replacements can accidentally produce a good outfit, so a perfect
score is neither possible nor expected.
"""

from __future__ import annotations

import random
from collections import Counter, defaultdict

from .normalization import UNKNOWN

NEGATIVE_TYPES = ("random_all", "one_swap", "hard_style")


def attr_key(item: dict) -> tuple:
    return (item["color"], item["style"], item["subtype"])


def signature(slots: dict, items_by_id: dict) -> tuple:
    return tuple(sorted((cat, *attr_key(items_by_id[i])) for cat, i in slots.items()))


class ItemPools:
    """(subset, category) -> sorted item ids, built from one split's outfits."""

    def __init__(self, outfits: list[dict]) -> None:
        pools: dict[tuple, set] = defaultdict(set)
        for outfit in outfits:
            for category, item_id in outfit["slots"].items():
                pools[(outfit["subset"], category)].add(item_id)
        self.pools = {key: sorted(ids) for key, ids in pools.items()}

    def get(self, subset: str, category: str) -> list[str]:
        return self.pools.get((subset, category), [])


def _pick(rng, candidates, original, items_by_id, attempts, predicate=None):
    original_attr = attr_key(items_by_id[original])
    for _ in range(attempts):
        if not candidates:
            return None
        choice = candidates[rng.randrange(len(candidates))]
        if choice == original or attr_key(items_by_id[choice]) == original_attr:
            continue
        if predicate is not None and not predicate(items_by_id[choice]):
            continue
        return choice
    return None


def _dominant_style(slots: dict, exclude: str, items_by_id: dict) -> str | None:
    styles = Counter(
        items_by_id[i]["style"] for c, i in slots.items() if c != exclude and items_by_id[i]["style"] != UNKNOWN
    )
    if not styles:
        return None
    top = max(styles.values())
    return sorted(s for s, n in styles.items() if n == top)[0]


def make_negative(kind, outfit, pools, items_by_id, rng, attempts):
    slots = dict(outfit["slots"])
    categories = sorted(slots)
    if kind == "random_all":
        replaced = []
        for category in categories:
            pick = _pick(rng, pools.get(outfit["subset"], category), slots[category], items_by_id, attempts)
            if pick is not None:
                slots[category] = pick
                replaced.append(category)
        if not replaced:
            return None
        return slots, replaced
    if kind == "one_swap":
        category = categories[rng.randrange(len(categories))]
        pick = _pick(rng, pools.get(outfit["subset"], category), slots[category], items_by_id, attempts)
        if pick is None:
            return None
        slots[category] = pick
        return slots, [category]
    if kind == "hard_style":
        order = categories[:]
        rng.shuffle(order)
        for category in order:
            dominant = _dominant_style(slots, category, items_by_id)
            if dominant is None:
                continue
            original_style = items_by_id[slots[category]]["style"]
            pool = [
                i
                for i in pools.get(outfit["subset"], category)
                if items_by_id[i]["style"] not in (UNKNOWN, dominant, original_style)
            ]
            pick = _pick(rng, pool, slots[category], items_by_id, attempts)
            if pick is not None:
                slots[category] = pick
                return slots, [category]
        return None
    raise ValueError(kind)


def build_examples(outfits, items_by_id, per_type, seed, attempts, split_name):
    """Positives plus negatives for one split. Returns a list of examples."""
    rng = random.Random(f"{seed}:{split_name}:negatives")
    pools = ItemPools(outfits)
    positive_signatures = {signature(o["slots"], items_by_id) for o in outfits}
    examples = []
    for outfit in outfits:
        examples.append(
            {"outfit_id": outfit["outfit_id"], "label": 1, "type": "positive", "slots": dict(outfit["slots"]), "replaced": []}
        )
        for kind in NEGATIVE_TYPES:
            made = 0
            for _ in range(per_type * 3):
                if made >= per_type:
                    break
                result = make_negative(kind, outfit, pools, items_by_id, rng, attempts)
                if result is None:
                    break
                slots, replaced = result
                if signature(slots, items_by_id) in positive_signatures:
                    continue
                examples.append(
                    {"outfit_id": outfit["outfit_id"], "label": 0, "type": kind, "slots": slots, "replaced": replaced}
                )
                made += 1
    return examples


def build_fitb(outfits, items_by_id, distractors, seed, attempts, split_name):
    """One question per (outfit, slot): the real item plus `distractors`
    same-category items from the same split and subset whose attributes
    differ from the real item and from each other."""
    rng = random.Random(f"{seed}:{split_name}:fitb")
    pools = ItemPools(outfits)
    questions = []
    for outfit in outfits:
        for category in sorted(outfit["slots"]):
            truth = outfit["slots"][category]
            seen_attrs = {attr_key(items_by_id[truth])}
            candidates = [truth]
            pool = pools.get(outfit["subset"], category)
            for _ in range(attempts * distractors):
                if len(candidates) > distractors or not pool:
                    break
                choice = pool[rng.randrange(len(pool))]
                attrs = attr_key(items_by_id[choice])
                if attrs in seen_attrs:
                    continue
                seen_attrs.add(attrs)
                candidates.append(choice)
            if len(candidates) == distractors + 1:
                questions.append(
                    {"outfit_id": outfit["outfit_id"], "slot": category, "candidates": candidates, "answer_index": 0}
                )
    return questions
