"""Negatives and fill-in-the-blank questions of graded difficulty (v3).

A swapped outfit is NOT assumed to be a bad outfit; it is "not the outfit the
person composed". Each kind isolates one property, so results per kind tell
what the model is sensitive to:

| kind | replacement for one garment (same slot, same split) | tests |
|---|---|---|
| random_all | every garment replaced at random | easy sanity check |
| one_swap | any garment of the same slot | general compatibility |
| type_swap | a DIFFERENT fine category (e.g. jeans -> pleated skirt) | garment-type compatibility |
| same_fine | the SAME fine category, any colour | style/colour/shape within a type |
| color_changed | same fine category, dominant colour at least 40 Delta E away | colour sensitivity |
| color_matched | same fine category, dominant colour within 12 Delta E | control: should be hard to tell apart |
| formality_swap | formal <-> athletic within the slot (documented category lists) | style-conflict heuristic |
| season_swap | shorts outfit gets a heavy coat, or heavy-coat outfit gets shorts (keyword heuristic) | season-conflict heuristic |

Replacements never come from the same garment identity (id / identical image /
near-duplicate) as any garment of the outfit, and a result equal to a real
outfit is rejected. The formality and season lists are heuristics, written
here so they can be read and challenged; they are not ground truth.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field

import numpy as np

from .color import INDEX as C
from .sets import Example, FitbQuestion

FORMAL_CATEGORIES = {"43", "46", "261", "263", "295", "296",  # pumps, heels, heeled boots, men's loafers / formal shoes
                     "279", "281",  # men's suit pants, men's suit
                     "236", "277", "4455"}  # blazers, men's suit / formal jacket
ATHLETIC_CATEGORIES = {"49", "268", "297", "298", "48", "293", "294",  # sneakers, flip-flops
                       "253", "284", "287", "288", "254",  # sweatpants, track pants, sports shorts, tennis skirt
                       "252", "256", "257", "286", "289", "285"}  # sports tops, track jackets, sports bra
SHORTS_CATEGORIES = {"29", "255", "280", "282", "288"}
HEAVY_COAT_WORDS = re.compile(r"\b(parka|puffer|down|shearling|fur|faux fur|wool coat|winter|duffle|duffel|peacoat|pea coat|quilted|padded)\b")

KINDS = ("random_all", "one_swap", "type_swap", "same_fine", "color_changed", "color_matched", "formality_swap", "season_swap")


@dataclass
class ItemInfo:
    slot: str
    fine: str
    group: int
    dom: np.ndarray  # dominant colour (L, a, b)
    formality: str  # 'formal' | 'athletic' | ''
    heavy_coat: bool
    shorts: bool


@dataclass
class SwapPools:
    info: dict[str, ItemInfo]
    by_slot: dict[str, list[str]] = field(default_factory=dict)
    by_fine: dict[tuple[str, str], list[str]] = field(default_factory=dict)
    by_formality: dict[tuple[str, str], list[str]] = field(default_factory=dict)
    heavy_coats: list[str] = field(default_factory=list)
    shorts: list[str] = field(default_factory=list)

    @classmethod
    def build(cls, info: dict[str, ItemInfo], outfits) -> "SwapPools":
        pools = cls(info)
        seen = set()
        for _, items in outfits:
            for item in items:
                if item in seen:
                    continue
                seen.add(item)
                it = info[item]
                pools.by_slot.setdefault(it.slot, []).append(item)
                pools.by_fine.setdefault((it.slot, it.fine), []).append(item)
                if it.formality:
                    pools.by_formality.setdefault((it.slot, it.formality), []).append(item)
                if it.heavy_coat:
                    pools.heavy_coats.append(item)
                if it.shorts:
                    pools.shorts.append(item)
        for table in (pools.by_slot, pools.by_fine, pools.by_formality):
            for key in table:
                table[key].sort()
        pools.heavy_coats.sort()
        pools.shorts.sort()
        return pools


def item_info(item_ids, slot_of, fine_of, group_of, color_of, text_of) -> dict[str, ItemInfo]:
    out = {}
    for i in item_ids:
        fine = fine_of[i]
        formality = "formal" if fine in FORMAL_CATEGORIES else "athletic" if fine in ATHLETIC_CATEGORIES else ""
        c = color_of[i]
        out[i] = ItemInfo(slot_of[i], fine, group_of[i], np.array([c[C["dom1_L"]], c[C["dom1_a"]], c[C["dom1_b"]]]),
                          formality, slot_of[i] == "outerwear" and bool(HEAVY_COAT_WORDS.search(text_of.get(i, "").lower())),
                          slot_of[i] == "bottoms" and (fine in SHORTS_CATEGORIES or " shorts" in f" {text_of.get(i, '').lower()}"))
    return out


def _pick(rng, pool, outfit_groups, info, predicate=None, attempts=60):
    if not pool:
        return None
    for _ in range(attempts):
        cand = pool[int(rng.integers(len(pool)))]
        if info[cand].group in outfit_groups:
            continue
        if predicate is None or predicate(cand):
            return cand
    return None


def delta_e(a: np.ndarray, b: np.ndarray) -> float:
    return float(np.linalg.norm(a - b))


def make_swap(kind: str, outfit_id: str, items: tuple, pools: SwapPools, rng, forbidden: set):
    info = pools.info
    groups = {info[i].group for i in items}
    new = list(items)
    if kind == "random_all":
        used = set(groups)
        for k, item in enumerate(items):
            choice = _pick(rng, pools.by_slot.get(info[item].slot, []), used, info)
            if choice is None:
                return None
            new[k] = choice
            used.add(info[choice].group)
        changed = tuple(info[i].slot for i in items)
    else:
        positions = list(range(len(items)))
        if kind == "formality_swap":
            positions = [k for k in positions if info[items[k]].formality]
        elif kind == "season_swap":
            has_shorts = any(info[i].shorts for i in items)
            has_coat = any(info[i].heavy_coat for i in items)
            if has_shorts and any(info[i].slot == "outerwear" for i in items):
                positions = [k for k in positions if info[items[k]].slot == "outerwear"]
            elif has_coat and any(info[i].slot == "bottoms" for i in items):
                positions = [k for k in positions if info[items[k]].slot == "bottoms"]
            else:
                positions = []
        if not positions:
            return None
        k = positions[int(rng.integers(len(positions)))]
        target = info[items[k]]
        if kind == "one_swap":
            pool, pred = pools.by_slot.get(target.slot, []), None
        elif kind == "type_swap":
            pool, pred = pools.by_slot.get(target.slot, []), (lambda c: info[c].fine != target.fine)
        elif kind == "same_fine":
            pool, pred = pools.by_fine.get((target.slot, target.fine), []), None
        elif kind == "color_changed":
            pool, pred = pools.by_fine.get((target.slot, target.fine), []), (lambda c: delta_e(info[c].dom, target.dom) >= 40)
        elif kind == "color_matched":
            pool, pred = pools.by_fine.get((target.slot, target.fine), []), (lambda c: delta_e(info[c].dom, target.dom) <= 12)
        elif kind == "formality_swap":
            other = "athletic" if target.formality == "formal" else "formal"
            pool, pred = pools.by_formality.get((target.slot, other), []), None
        elif kind == "season_swap":
            pool = pools.heavy_coats if target.slot == "outerwear" else pools.shorts
            pred = None
        else:
            raise ValueError(kind)
        choice = _pick(rng, pool, groups, info, pred)
        if choice is None:
            return None
        new[k] = choice
        changed = (target.slot,)
    if frozenset(new) in forbidden:
        return None
    return Example(outfit_id, tuple(new), 0, kind, changed)


def build_eval(outfits, pools: SwapPools, kinds, seed: int, forbidden: set) -> list[Example]:
    rng = np.random.default_rng(seed)
    out = []
    for outfit_id, items in outfits:
        out.append(Example(outfit_id, tuple(items), 1, "positive"))
        for kind in kinds:
            for _ in range(3):
                swap = make_swap(kind, outfit_id, tuple(items), pools, rng, forbidden)
                if swap is not None:
                    out.append(swap)
                    break
    return out


def build_fitb_v3(outfits, pools: SwapPools, mode: str, seed: int, distractors: int = 3) -> list[FitbQuestion]:
    """mode: 'slot' (any garment of the slot), 'fine' (same fine category),
    'color' (same fine category, every candidate's dominant colour at least
    25 Delta E from the answer and 15 from the other distractors)."""
    rng = np.random.default_rng(seed)
    info = pools.info
    out = []
    for outfit_id, items in outfits:
        k = int(rng.integers(len(items)))
        answer = items[k]
        target = info[answer]
        groups = {info[i].group for i in items}
        pool = pools.by_slot.get(target.slot, []) if mode == "slot" else pools.by_fine.get((target.slot, target.fine), [])
        chosen: list[str] = []
        for _ in range(distractors * 40):
            if len(chosen) == distractors or not pool:
                break
            cand = pool[int(rng.integers(len(pool)))]
            if info[cand].group in groups or cand in chosen:
                continue
            if mode == "color":
                if delta_e(info[cand].dom, target.dom) < 25 or any(delta_e(info[cand].dom, info[c].dom) < 15 for c in chosen):
                    continue
            chosen.append(cand)
            groups = groups | {info[cand].group}
        if len(chosen) < distractors:
            continue
        candidates = [answer] + chosen
        order = rng.permutation(len(candidates))
        candidates = [candidates[i] for i in order]
        context = tuple(i for j, i in enumerate(items) if j != k)
        out.append(FitbQuestion(outfit_id, context, tuple(candidates), int(np.where(order == 0)[0][0]), target.slot))
    return out
