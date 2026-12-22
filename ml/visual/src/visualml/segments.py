"""Garment styling segments for Polyvore outfits.

These are styling segments of the GARMENTS, used only to measure and balance
training. They are not the gender of a person and nothing is inferred from
photographs. Evidence, from strongest to weakest:

1. Polyvore's own taxonomy on the garment:
   * the category path stored in item metadata (field spelled `catgeories` in
     the dataset), whose root is "Women's Fashion" or "Men's Fashion";
   * the category id, when it belongs to Polyvore's men's category tree
     (categories.csv names starting with "male").
2. Garment types that Polyvore files only under women's categories (dress,
   skirt, heels, pumps, blouse, swimsuit, ...), used as an inferred signal
   for untagged garments.
3. Words in the outfit title and item texts (men's / women's ...): recorded,
   but only used to describe neutral outfits, never to label one.

Outfit segment from its scored garments (the ones the model sees):

| segment | rule | confidence |
|---|---|---|
| menswear | at least one men's-taxonomy garment, no women's-taxonomy or women-only type | confirmed if every scored garment is men's-taxonomy, otherwise high-confidence |
| womenswear | at least one women's-taxonomy garment or women-only type, no men's-taxonomy garment | confirmed if every scored garment is women's-taxonomy, otherwise high-confidence |
| mixed | men's-taxonomy garments together with women's ones | - |
| neutral | no gendered garment evidence (e.g. untagged t-shirt, jeans, sneakers) | ambiguous / unknown |
"""

from __future__ import annotations

import csv
import re
from collections import Counter, defaultdict
from pathlib import Path

WOMEN_ONLY_TYPES = {"dress", "gown", "skirt", "long skirt", "blouse", "pump", "heels", "tennis skirt", "sports bra",
                    "romper", "lingerie top", "lingerie bottom", "swimsuit top", "one-piece swimsuit", "swimsuit",
                    "over-the-knee boots", "heeled boots", "booties", "tunic"}
MALE_WORDS = re.compile(r"\b(men|mens|men's|man's|male|boy|boys|gentleman|gentlemen|guy|guys|menswear|groom)\b")
FEMALE_WORDS = re.compile(r"\b(women|womens|women's|woman|woman's|ladies|lady|girl|girls|female|womenswear|bride)\b")
SEGMENTS = ("menswear", "womenswear", "mixed", "neutral")


def category_names(categories_csv: Path) -> dict[str, set[str]]:
    names: dict[str, set[str]] = defaultdict(set)
    with open(categories_csv, encoding="utf-8", newline="") as handle:
        for row in csv.reader(handle):
            if len(row) >= 3 and row[0].strip().isdigit():
                names[row[0].strip()].add(row[1].strip().lower())
    return names


class SegmentLabeler:
    def __init__(self, metadata: dict, categories_csv: Path, outfit_titles: dict | None = None):
        self.metadata = metadata
        self.titles = outfit_titles or {}
        names = category_names(categories_csv)
        self.men_tree = {c for c, n in names.items() if n and all(x.startswith("male") for x in n)}
        self.women_only = {c for c, n in names.items() if n and all(x in WOMEN_ONLY_TYPES for x in n)}

    def garment(self, item_id: str) -> str:
        """'men' / 'women' (taxonomy), 'women_type' (inferred from type), 'untagged'."""
        meta = self.metadata.get(item_id, {})
        path = meta.get("catgeories") or meta.get("categories")
        root = path[0] if isinstance(path, list) and path else ""
        cid = str(meta.get("category_id", ""))
        if root == "Men's Fashion" or (cid in self.men_tree and root != "Women's Fashion"):
            return "men"
        if root == "Women's Fashion":
            return "women"
        if cid in self.women_only:
            return "women_type"
        return "untagged"

    def text_signal(self, set_id: str, item_ids) -> tuple[bool, bool]:
        entry = self.titles.get(set_id, "")
        title = (entry.get("title") or entry.get("url_name") or "") if isinstance(entry, dict) else str(entry)
        texts = [title] + [f"{self.metadata.get(i, {}).get('title') or ''} {self.metadata.get(i, {}).get('url_name') or ''}" for i in item_ids]
        text = " ".join(texts).lower()
        return bool(MALE_WORDS.search(text)), bool(FEMALE_WORDS.search(text))

    def outfit(self, set_id: str, scored_items, all_items=None) -> dict:
        tags = Counter(self.garment(i) for i in scored_items)
        n = len(scored_items)
        men, women, women_type = tags["men"], tags["women"], tags["women_type"]
        male_text, female_text = self.text_signal(set_id, all_items or scored_items)
        if men and (women or women_type):
            segment, confidence = "mixed", "high"
        elif men:
            segment, confidence = "menswear", "confirmed" if men == n else "high"
        elif women or women_type:
            segment, confidence = "womenswear", "confirmed" if women == n else "high"
        else:
            segment, confidence = "neutral", "ambiguous"
        return {"segment": segment, "confidence": confidence, "garment_tags": dict(tags),
                "male_text": male_text, "female_text": female_text}


def summarize(labels: dict[str, dict]) -> dict:
    by = Counter((v["segment"], v["confidence"]) for v in labels.values())
    text = Counter((v["segment"], "male_text" if v["male_text"] else "", "female_text" if v["female_text"] else "")
                   for v in labels.values())
    return {"outfits": len(labels),
            "segment_counts": dict(Counter(v["segment"] for v in labels.values())),
            "segment_confidence_counts": {f"{s}|{c}": n for (s, c), n in sorted(by.items())},
            "text_signals": {"|".join(x for x in k if x): n for k, n in sorted(text.items())}}
