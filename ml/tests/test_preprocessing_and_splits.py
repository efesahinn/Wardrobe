from conftest import make_synthetic_dataset

from src.preprocessing import project_outfit
from src.splitting import assign_splits, kfold_groups, leakage_audit, link_groups


def row(item_id, source_category, subtype="unknown"):
    return {"item_id": item_id, "source_category": source_category, "subtype": subtype}


def test_projection_prefers_outer_top_layer_and_drops_accessories():
    slots, notes, reason = project_outfit([
        row("t1", "inner_top"), row("t2", "mid_layer_top"), row("b", "bottom"), row("s", "shoes"), row("bag", "bag"),
    ])
    assert reason is None
    assert slots == {"tops": "t2", "bottoms": "b", "shoes": "s"}
    assert "layered_top_reduced_to_outer_layer" in notes


def test_projection_drops_leggings_under_skirt():
    slots, notes, _ = project_outfit([
        row("t", "inner_top"), row("l", "bottom", "leggings"), row("k", "bottom", "skirt"), row("s", "shoes"),
    ])
    assert slots["bottoms"] == "k" and "hosiery_dropped" in notes


def test_projection_exclusions():
    assert project_outfit([row("t", "inner_top"), row("b", "bottom")])[2] == "no_shoes"
    assert project_outfit([row("o", "outerwear"), row("b", "bottom"), row("s", "shoes")])[2] == "no_top"
    assert project_outfit([row("d", "onepiece"), row("b", "bottom"), row("s", "shoes")])[2] == "onepiece_with_bottom"
    slots, _, reason = project_outfit([row("d", "onepiece"), row("s", "shoes"), row("o", "outerwear")])
    assert reason is None and slots == {"dresses": "d", "shoes": "s", "outerwear": "o"}


def test_outfits_sharing_an_item_stay_together():
    _, outfits = make_synthetic_dataset(30)
    outfits[1]["source_item_ids"].append(outfits[0]["source_item_ids"][0])  # shared item
    groups = link_groups(outfits)
    assert groups[outfits[0]["outfit_id"]] == groups[outfits[1]["outfit_id"]]
    split = assign_splits(outfits, {"train": 0.7, "val": 0.15, "test": 0.15}, seed=3)
    assert split[outfits[0]["outfit_id"]] == split[outfits[1]["outfit_id"]]
    assert split == assign_splits(outfits, {"train": 0.7, "val": 0.15, "test": 0.15}, seed=3)  # deterministic
    assert set(split.values()) == {"train", "val", "test"}


def test_leakage_audit_reports_zero_shared_ids():
    items, outfits = make_synthetic_dataset(40)
    split = assign_splits(outfits, {"train": 0.7, "val": 0.15, "test": 0.15}, seed=1)
    audit = leakage_audit(outfits, split, items)
    assert audit["item_ids_shared_between_splits"] == 0


def test_kfold_groups_cover_every_outfit():
    _, outfits = make_synthetic_dataset(25)
    ids = [o["outfit_id"] for o in outfits]
    folds = kfold_groups(ids, link_groups(outfits), 5, seed=0)
    assert set(folds) == set(ids) and set(folds.values()) == set(range(5))
