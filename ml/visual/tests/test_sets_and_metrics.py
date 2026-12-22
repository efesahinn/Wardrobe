import numpy as np
import pytest

from visualml.metrics import OutfitBootstrap, auc, fitb_question_stats, weighted_auc
from visualml.sets import Batcher, Item, Outfit, Pools, build_examples, build_fitb, fitb_as_examples


def _world(n=30, seed=0):
    rng = np.random.default_rng(seed)
    items, outfits = {}, []
    for k in range(n):
        ids = []
        for slot in ("tops", "bottoms", "shoes"):
            item_id = f"{slot}{k}"
            items[item_id] = Item(item_id, slot, f"{slot}_fine{int(rng.integers(3))}")
            ids.append(item_id)
        outfits.append(Outfit(f"o{k}", tuple(ids)))
    return items, outfits


def test_negatives_stay_in_slot_and_never_equal_a_real_outfit():
    items, outfits = _world()
    pools = Pools(items, outfits)
    forbidden = {frozenset(o.items) for o in outfits}
    examples = build_examples(outfits, pools, {"random_all": 1, "one_swap": 2, "one_swap_same_fine": 1}, 3, 50, forbidden)
    by_id = {o.outfit_id: o for o in outfits}
    for e in examples:
        if e.label == 0:
            assert frozenset(e.items) not in forbidden
            assert [items[i].slot for i in e.items] == [items[i].slot for i in by_id[e.outfit_id].items]
            if e.kind == "one_swap_same_fine":
                changed = [(a, b) for a, b in zip(e.items, by_id[e.outfit_id].items) if a != b]
                assert len(changed) == 1 and items[changed[0][0]].fine == items[changed[0][1]].fine
    assert sum(e.label for e in examples) == len(outfits)


def test_example_building_is_deterministic():
    items, outfits = _world()
    pools = Pools(items, outfits)
    a = build_examples(outfits, pools, {"one_swap": 2}, 11, 50, set())
    b = build_examples(outfits, pools, {"one_swap": 2}, 11, 50, set())
    assert [e.items for e in a] == [e.items for e in b]


def test_fitb_correct_answer_and_same_slot_distractors():
    items, outfits = _world()
    questions = build_fitb(outfits, Pools(items, outfits), 3, 5, 50)
    assert questions
    by_id = {o.outfit_id: o for o in outfits}
    for q in questions:
        truth = q.candidates[q.correct]
        assert truth in by_id[q.outfit_id].items
        assert len(set(q.candidates)) == 4
        assert {items[c].slot for c in q.candidates} == {q.blank_slot}
    flat = fitb_as_examples(questions)
    assert sum(e.label for e in flat) == len(questions)


def test_auc_handles_ties_and_matches_weighted_version():
    labels = np.array([1, 0, 1, 0, 1, 0])
    scores = np.array([0.9, 0.9, 0.5, 0.1, 0.5, 0.5])
    assert auc(labels, scores) == pytest.approx(weighted_auc(labels, scores, np.ones(6)))
    assert auc([1, 0], [1.0, 1.0]) == 0.5
    rng = np.random.default_rng(0)
    y, s, w = rng.integers(0, 2, 200), rng.normal(size=200), rng.integers(0, 3, 200)
    expanded_y, expanded_s = np.repeat(y, w), np.repeat(s, w)
    assert weighted_auc(y, s, w) == pytest.approx(auc(expanded_y, expanded_s))


def test_fitb_tie_credit_is_fractional():
    assert fitb_question_stats([1.0, 1.0, 1.0, 1.0], 0)[0] == 0.25
    assert fitb_question_stats([2.0, 1.0, 0.0, 0.0], 0) == (1.0, 1.0, 1.0)
    assert fitb_question_stats([0.0, 1.0, 0.0, 0.0], 0)[0] == 0.0


def test_bootstrap_weights_cover_every_example_of_an_outfit():
    boot = OutfitBootstrap(["a", "b", "c"], 50, 0)
    w = boot.weights(["a", "a", "b"])
    assert w.shape == (50, 3) and (w[:, 0] == w[:, 1]).all()


def test_batcher_pads_and_masks():
    vectors = np.eye(4, dtype=np.float32)
    batcher = Batcher(vectors, {"a": 0, "b": 1, "c": 2}, {"a": "tops", "b": "bottoms", "c": "shoes"}, ["tops", "bottoms", "shoes"])
    x, c, m = batcher.arrays([("a", "b"), ("a", "b", "c")])
    assert x.shape == (2, 3, 4) and m.tolist() == [[True, True, False], [True, True, True]]
    assert c.tolist() == [[1, 2, 0], [1, 2, 3]]
