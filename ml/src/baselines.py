"""Non-learned scorers used for comparison.

simple_rules_score
    A transparent category/colour/style rule scorer written for this
    evaluation (it is NOT the Wardrobe+ engine).

engine_port_score
    A line-by-line Python port of OutfitEngine._scorePieces from
    lib/features/outfit_recommendations/domain/outfit_engine.dart
    (feature/digital-wardrobe @ 71cd155) for the no-weather,
    no-preferred-styles case. The pipeline checks this port against the real
    Dart engine (ml/dart_reference/bin/engine_eval.dart) on every evaluation
    case and refuses to report engine numbers if they disagree.
"""

from __future__ import annotations

from .normalization import UNKNOWN

ENGINE_NEUTRAL = {"black", "white", "gray", "grey", "beige", "navy", "brown"}
ENGINE_OCCASION_MATCHES = {
    "casual": ["casual", "everyday"],
    "business": ["business", "work", "office"],
    "formal": ["formal", "elegant", "dressy"],
    "sport": ["sport", "athletic", "active"],
}
ENGINE_OCCASIONS = ["casual", "business", "formal", "sport"]


def simple_rules_score(normalized: list[dict], neutral: set) -> float:
    score = 0.0
    colors = [x["color"] for x in normalized]
    styles = [x["style"] for x in normalized]
    n = len(normalized)
    for i in range(n):
        for j in range(i + 1, n):
            a, b = colors[i], colors[j]
            if a != UNKNOWN and b != UNKNOWN and (a == b or a in neutral or b in neutral):
                score += 1.0
            if styles[i] != UNKNOWN and styles[j] != UNKNOWN:
                score += 1.0 if styles[i] == styles[j] else -1.0
    accents = {c for c in colors if c != UNKNOWN and c not in neutral}
    score -= max(0, len(accents) - 1)
    return score


def _engine_item_score(item: dict, occasion: str, season: str) -> int:
    item_season = item.get("season", "allSeasons")
    score = 1 if item_season == "allSeasons" else 3 if item_season == season else -2
    style = (item.get("style") or "").lower()
    if any(match in style for match in ENGINE_OCCASION_MATCHES[occasion]):
        score += 8
    elif any(other != occasion and other in style for other in ENGINE_OCCASIONS):
        score -= 5
    return score


def engine_color_score(first: str, second: str) -> int:
    a = first.strip().lower()
    b = second.strip().lower()
    return 2 if a == b or a in ENGINE_NEUTRAL or b in ENGINE_NEUTRAL else 0


def engine_needs_outerwear(season: str) -> bool:
    return season in ("autumn", "winter")


def engine_port_parts(pieces: list[dict], occasion: str, season: str) -> dict:
    """pieces: dicts with category, color, style, season (app strings)."""
    item_part = sum(_engine_item_score(p, occasion, season) for p in pieces)
    color_part = 0
    for i in range(len(pieces)):
        for j in range(i + 1, len(pieces)):
            color_part += engine_color_score(pieces[i]["color"], pieces[j]["color"])
    outer_part = 3 if engine_needs_outerwear(season) and any(p["category"] == "outerwear" for p in pieces) else 0
    return {"item": item_part, "color": color_part, "outerwear": outer_part, "total": item_part + color_part + outer_part}


def engine_port_score(pieces: list[dict], occasion: str, season: str) -> int:
    return engine_port_parts(pieces, occasion, season)["total"]
