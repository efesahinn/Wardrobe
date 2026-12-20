"""Keyword normalization shared by preprocessing, the reference scorer and export.

The algorithm is deliberately simple so the Dart scorer can reproduce it
exactly (see reports/integration_contract.md, section 3):

1. ASCII-lowercase the text (only A-Z change; other characters are untouched).
2. Replace every run of characters outside [a-z0-9] with one space.
3. Pad with one space on each side.
4. For each phrase in table order, find its first occurrence as " phrase ".
5. match == "first": keep the match with the smallest start index.
   match == "last":  keep the match with the largest end index.
   Ties go to the longer phrase, then to the earlier table entry.
6. Values listed in low_priority_values are used only when no other value
   matched anywhere in the text.
7. No match -> "unknown".
"""

from __future__ import annotations

from dataclasses import dataclass

UNKNOWN = "unknown"

_ASCII_LOWER = {code: code + 32 for code in range(ord("A"), ord("Z") + 1)}


def normalize_text(text: str | None) -> str:
    """Steps 1-3. Returns the padded token string, e.g. ' navy blue '."""
    if not text:
        return " "
    lowered = text.translate(_ASCII_LOWER)
    out = []
    previous_space = True
    for char in lowered:
        if ("a" <= char <= "z") or ("0" <= char <= "9"):
            out.append(char)
            previous_space = False
        elif not previous_space:
            out.append(" ")
            previous_space = True
    body = "".join(out).strip()
    return f" {body} " if body else " "


@dataclass(frozen=True)
class KeywordTable:
    phrases: tuple[tuple[str, str], ...]
    values: tuple[str, ...]
    match: str
    low_priority: frozenset[str]

    @classmethod
    def from_config(cls, table: dict) -> "KeywordTable":
        match = table["match"]
        if match not in ("first", "last"):
            raise ValueError(f"Unsupported match mode: {match}")
        values = tuple(table["values"])
        phrases = []
        for phrase, value in table["phrases"]:
            if value not in values:
                raise ValueError(f"Phrase {phrase!r} maps to unknown value {value!r}")
            if normalize_text(phrase) != f" {phrase} ":
                raise ValueError(f"Phrase {phrase!r} is not already normalized")
            phrases.append((phrase, value))
        return cls(tuple(phrases), values, match, frozenset(table.get("low_priority_values", [])))

    def lookup(self, text: str | None) -> str:
        padded = normalize_text(text)
        if padded == " ":
            return UNKNOWN
        best: tuple | None = None  # (rank_key, value)
        best_low: tuple | None = None
        for order, (phrase, value) in enumerate(self.phrases):
            start = padded.find(f" {phrase} ")
            if start < 0:
                continue
            end = start + len(phrase)
            if self.match == "first":
                key = (start, -len(phrase), order)
            else:
                key = (-end, -len(phrase), order)
            if value in self.low_priority:
                if best_low is None or key < best_low[0]:
                    best_low = (key, value)
            elif best is None or key < best[0]:
                best = (key, value)
        if best is not None:
            return best[1]
        if best_low is not None:
            return best_low[1]
        return UNKNOWN


@dataclass(frozen=True)
class Normalizer:
    color: KeywordTable
    style: KeywordTable
    subtype: KeywordTable
    scored_categories: tuple[str, ...]
    neutral_colors: frozenset[str]

    @classmethod
    def from_config(cls, vocab: dict) -> "Normalizer":
        return cls(
            color=KeywordTable.from_config(vocab["color"]),
            style=KeywordTable.from_config(vocab["style"]),
            subtype=KeywordTable.from_config(vocab["subtype"]),
            scored_categories=tuple(vocab["scored_categories"]),
            neutral_colors=frozenset(vocab["neutral_colors"]),
        )

    def normalize_item(self, item: dict) -> dict:
        """Wardrobe+ item fields -> model attributes.

        item keys (all optional except category): category, color, style,
        subcategory, name. Missing values become "unknown".
        """
        subtype = self.subtype.lookup(item.get("subcategory"))
        if subtype == UNKNOWN:
            subtype = self.subtype.lookup(item.get("name"))
        return {
            "category": item.get("category", UNKNOWN),
            "color": self.color.lookup(item.get("color")),
            "style": self.style.lookup(item.get("style")),
            "subtype": subtype,
        }
