"""Polyvore -> tasks this package can train and evaluate.

Two task shapes:

* app_shape: each outfit is projected onto what Wardrobe+ can generate
  (one top + one bottom, or one all-body piece as 'dresses'; plus shoes;
  optional single outerwear). Bags, jewellery, hats, scarves, sunglasses and
  other accessories are dropped, as in the FashionStylist projection.
* official: every item of the outfit, with Polyvore's semantic categories,
  scored on Polyvore's own compatibility and fill-in-the-blank questions, so
  results can be set beside published numbers for the same split.
"""

from __future__ import annotations

import hashlib
import re
from collections import Counter

from .polyvore import PolyvoreDataset
from .sets import FitbQuestion, Example, Item, Outfit

APP_SLOT = {"tops": "tops", "bottoms": "bottoms", "all-body": "dresses", "outerwear": "outerwear", "shoes": "shoes"}
APP_SLOTS = ["tops", "bottoms", "dresses", "outerwear", "shoes"]
SEMANTIC = ["tops", "bottoms", "all-body", "outerwear", "shoes", "bags", "jewellery", "accessories", "sunglasses", "hats", "scarves"]

MALE = re.compile(r"\b(men|mens|men's|man|male|boy|boys|gentleman|gentlemen|guy|guys|menswear|groom|dad)\b")
FEMALE = re.compile(r"\b(women|womens|women's|woman|ladies|lady|girl|girls|female|womenswear|bride|mom)\b")
FEMALE_CODED = re.compile(r"\b(dress|dresses|skirt|skirts|heel|heels|pump|pumps|stiletto|stilettos|bra|blouse|bikini|lingerie|"
                          r"tights|clutch|handbag|purse|camisole|romper|jumpsuit|ballet flats?|mini|maxi)\b")
FORMAL = re.compile(r"\b(formal|office|work|business|suit|tuxedo|blazer|wedding|interview|elegant|evening|gala|cocktail)\b")
CASUAL = re.compile(r"\b(casual|weekend|everyday|street|streetwear|sport|sporty|athleisure|gym|lazy|chill|relaxed)\b")
SEASON = {"winter": re.compile(r"\b(winter|snow|cold|christmas|holiday)\b"), "summer": re.compile(r"\b(summer|beach|sun|hot|vacation)\b"),
          "spring": re.compile(r"\b(spring|easter)\b"), "autumn": re.compile(r"\b(fall|autumn|halloween)\b")}


def stable_order(keys) -> list[str]:
    """Deterministic pseudo-random order that does not depend on file order."""
    return sorted(keys, key=lambda k: hashlib.sha256(str(k).encode()).hexdigest())


def project_app_shape(ds: PolyvoreDataset, item_ids: list[str]) -> tuple[tuple[str, ...] | None, str | None, list[str]]:
    by_slot: dict[str, list[str]] = {}
    for item_id in item_ids:
        slot = APP_SLOT.get(ds.semantic(item_id))
        if slot:
            by_slot.setdefault(slot, []).append(item_id)
    notes = []
    if not by_slot.get("shoes"):
        return None, "no_shoes", notes
    chosen = [by_slot["shoes"][0]]
    if by_slot.get("dresses"):
        if by_slot.get("bottoms"):
            return None, "all_body_with_bottom", notes
        chosen.append(by_slot["dresses"][0])
        if by_slot.get("tops"):
            notes.append("top_with_all_body_dropped")
    else:
        if not by_slot.get("tops"):
            return None, "no_top", notes
        if not by_slot.get("bottoms"):
            return None, "no_bottom", notes
        chosen += [by_slot["tops"][0], by_slot["bottoms"][0]]
        if len(by_slot["tops"]) > 1:
            notes.append("extra_top_dropped")
    if by_slot.get("outerwear"):
        chosen.append(by_slot["outerwear"][0])
    dropped = [ds.semantic(i) for i in item_ids if APP_SLOT.get(ds.semantic(i)) is None]
    if dropped:
        notes.append("accessories_dropped")
    return tuple(chosen), None, notes


def outfit_text(ds: PolyvoreDataset, set_id: str, item_ids) -> str:
    entry = ds.outfit_titles.get(set_id, "")
    if isinstance(entry, dict):
        title = entry.get("title") or entry.get("url_name") or ""
    else:
        title = str(entry)
    return (title + " " + " ".join(ds.text(i) for i in item_ids)).lower()


def gender_signal(ds: PolyvoreDataset, set_id: str, item_ids) -> dict:
    text = outfit_text(ds, set_id, item_ids)
    fine = " ".join(ds.fine(i).lower() for i in item_ids)
    male, female = bool(MALE.search(text)), bool(FEMALE.search(text))
    coded = bool(FEMALE_CODED.search(fine + " " + text)) or any(ds.semantic(i) == "all-body" for i in item_ids)
    return {"male_words": male, "female_words": female, "female_coded_items": coded,
            "likely_menswear": male and not female and not coded}


def occasion_season_signal(ds: PolyvoreDataset, set_id: str, item_ids) -> dict:
    text = outfit_text(ds, set_id, item_ids)
    return {"formal": bool(FORMAL.search(text)), "casual": bool(CASUAL.search(text)),
            **{f"season_{k}": bool(p.search(text)) for k, p in SEASON.items()}}


def app_shape_outfits(ds: PolyvoreDataset, split: str, limit: int | None = None):
    kept, reasons, notes = [], Counter(), Counter()
    for outfit in ds.outfits(split):
        items, reason, n = project_app_shape(ds, outfit.item_ids)
        if items is None:
            reasons[reason] += 1
            continue
        notes.update(n)
        kept.append(Outfit(outfit.set_id, items))
    if limit is not None and len(kept) > limit:
        order = stable_order(o.outfit_id for o in kept)[:limit]
        keep = set(order)
        kept = [o for o in kept if o.outfit_id in keep]
    return kept, {"excluded": dict(reasons), "notes": dict(notes)}


def official_outfits(ds: PolyvoreDataset, split: str, limit: int | None = None) -> list[Outfit]:
    outfits = [Outfit(o.set_id, tuple(o.item_ids)) for o in ds.outfits(split)]
    if limit is not None and len(outfits) > limit:
        keep = set(stable_order(o.outfit_id for o in outfits)[:limit])
        outfits = [o for o in outfits if o.outfit_id in keep]
    return outfits


def official_questions(ds: PolyvoreDataset, split: str, keep_sets: set | None = None):
    """Polyvore's own compatibility and FITB questions as this package's types.
    A compatibility negative mixes several outfits, so each question is its own
    bootstrap unit (outfit_id = 'compat<i>')."""
    examples = []
    for k, q in enumerate(ds.compatibility(split)):
        if keep_sets is not None and not set(q.set_ids) <= keep_sets:
            continue
        examples.append(Example(f"compat{k}", tuple(q.item_ids), q.label, "positive" if q.label == 1 else "official_negative"))
    questions = []
    for q in ds.fitb(split):
        if keep_sets is not None and q.set_id not in keep_sets:
            continue
        questions.append(FitbQuestion(q.set_id, tuple(q.question_ids), tuple(q.answer_ids), q.correct_index,
                                      ds.semantic(q.answer_ids[q.correct_index])))
    return examples, questions


def make_items(ds: PolyvoreDataset, item_ids, shape: str) -> dict[str, Item]:
    out = {}
    for i in item_ids:
        semantic = ds.semantic(i)
        slot = APP_SLOT.get(semantic, semantic) if shape == "app_shape" else semantic
        out[i] = Item(i, slot, ds.fine(i))
    return out
