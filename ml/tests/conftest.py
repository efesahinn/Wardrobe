"""Test helpers. Fixtures here are SYNTHETIC (hand-made outfits for unit
tests); they are never used to train the exported model."""

import random
import sys
from pathlib import Path

import pytest

ML_ROOT = Path(__file__).resolve().parent.parent
if str(ML_ROOT) not in sys.path:
    sys.path.insert(0, str(ML_ROOT))

from src.common import vocabulary_config  # noqa: E402


@pytest.fixture(scope="session")
def vocab():
    return vocabulary_config()


def make_synthetic_dataset(n_outfits: int = 60, seed: int = 0):
    """SYNTHETIC fixture: outfits where 'good' outfits share one style and use
    neutral colours, so a working pipeline must find signal."""
    rng = random.Random(seed)
    styles = ["business", "street", "sport"]
    colors = {"business": ["navy", "gray", "white"], "street": ["black", "red", "white"], "sport": ["gray", "blue", "green"]}
    subtypes = {"tops": "shirt", "bottoms": "trousers", "shoes": "sneakers", "outerwear": "jacket"}
    items, outfits = {}, []
    for o in range(n_outfits):
        style = styles[o % 3]
        subset = "Female" if o % 2 else "Male"
        slots = {}
        for category in ("tops", "bottoms", "shoes") + (("outerwear",) if o % 4 == 0 else ()):
            item_id = f"syn_{o}_{category}"
            items[item_id] = {
                "item_id": item_id, "category": category, "color": rng.choice(colors[style]), "style": style,
                "subtype": subtypes[category], "title_key": f"{style} {category} {o}", "raw_color": "", "raw_style": "",
            }
            slots[category] = item_id
        outfits.append({
            "outfit_id": f"syn_o{o}", "subset": subset, "gender_group": "women" if subset == "Female" else "men",
            "source_item_ids": list(slots.values()), "slots": slots, "seasons": ["winter"], "season_raw": "Winter",
            "occasion_raw": "Business", "app_occasion": "business",
        })
    return items, outfits
