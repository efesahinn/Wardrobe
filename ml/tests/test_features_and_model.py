import math

import numpy as np
import pytest
from conftest import make_synthetic_dataset
from sklearn.metrics import roc_auc_score

from src.baselines import engine_port_score
from src.evaluation import fitb_credit, weighted_auc_batch
from src.feature_engineering import feature_model, fit_tables
from src.negatives import attr_key, build_examples, build_fitb, signature
from src.scorer import CompatibilityScorer
from src.training import FEATURE_SETS, StandardizedLogistic, prepare, to_matrix


def tiny_tables(vocab):
    outfits = [
        [{"category": "tops", "color": "navy", "style": "business", "subtype": "shirt"},
         {"category": "bottoms", "color": "beige", "style": "business", "subtype": "trousers"}],
        [{"category": "tops", "color": "navy", "style": "unknown", "subtype": "shirt"},
         {"category": "bottoms", "color": "beige", "style": "minimal", "subtype": "jeans"}],
    ]
    return fit_tables(outfits, vocab, k=2.0, decimals=6)


def test_pmi_formula_and_symmetry(vocab):
    tables = tiny_tables(vocab)
    keys = tables["color"]["keys"]
    matrix = tables["color"]["matrix"]
    navy, beige, red = keys.index("navy"), keys.index("beige"), keys.index("red")
    # ordered counts: n(navy,beige) = 2, row totals 2 and 2, grand total 4 -> e = 1
    assert matrix[navy][beige] == pytest.approx(math.log((2 + 2) / (1 + 2)), abs=1e-6)
    assert matrix[navy][beige] == matrix[beige][navy]
    assert matrix[red][navy] == pytest.approx(0.0)  # never seen: n = e = 0
    assert tables["style"]["pair_observations"] == 1  # unknown style pair skipped


def test_features_handle_unknowns_and_order(vocab):
    scorer = CompatibilityScorer(feature_model(vocab, tiny_tables(vocab)))
    items = [
        {"category": "shoes", "color": "Multicolor", "name": "Shoes"},
        {"category": "tops", "color": "Navy", "style": "Business", "subcategory": "Shirt"},
        {"category": "bottoms", "color": "Beige", "subcategory": "Chinos"},
        {"category": "accessories", "color": "Gold", "name": "Watch"},
    ]
    normalized = scorer.scored_items(items)
    assert [x["category"] for x in normalized] == ["tops", "bottoms", "shoes"]
    features = scorer.compute_all_features(normalized)
    assert features["unknown_color_rate"] == pytest.approx(1 / 3)
    assert features["unknown_style_rate"] == pytest.approx(2 / 3)
    assert features["style_pmi_mean"] == 0.0  # no pair with two known styles
    assert features["style_conflict_rate"] == 0.0
    assert features["accent_color_count"] == 0.0  # navy and beige are neutral
    assert scorer.scored_items(list(reversed(items))) == normalized
    with pytest.raises(ValueError):
        scorer.compute_all_features([])


def test_negatives_are_same_category_and_differ_from_original():
    items, outfits = make_synthetic_dataset(30)
    examples = build_examples(outfits, items, per_type=2, seed=0, attempts=50, split_name="t")
    positives = {signature(o["slots"], items) for o in outfits}
    by_id = {o["outfit_id"]: o for o in outfits}
    for example in examples:
        if example["label"] == 1:
            continue
        original = by_id[example["outfit_id"]]["slots"]
        assert set(example["slots"]) == set(original)  # category structure preserved
        assert signature(example["slots"], items) not in positives
        for category in example["replaced"]:
            assert attr_key(items[example["slots"][category]]) != attr_key(items[original[category]])
    assert {e["type"] for e in examples} == {"positive", "random_all", "one_swap", "hard_style"}


def test_fitb_questions_have_distinct_candidates():
    items, outfits = make_synthetic_dataset(30)
    for question in build_fitb(outfits, items, 3, seed=0, attempts=50, split_name="t"):
        attrs = [attr_key(items[c]) for c in question["candidates"]]
        assert len(question["candidates"]) == 4 and len(set(attrs)) == 4
        assert all(items[c]["category"] == question["slot"] for c in question["candidates"])


def test_pipeline_learns_signal_on_synthetic_fixture(vocab):
    """SYNTHETIC fixture: checks the training code path end to end; the
    numbers say nothing about real fashion data."""
    items, outfits = make_synthetic_dataset(90, seed=4)
    cfg = {"pmi_smoothing_k": 2.0, "table_decimals": 6, "max_resample_attempts": 50, "train_negatives_per_type": 2,
           "eval_negatives_per_type": 1, "fitb_distractors": 3, "oof_folds": 3}
    data = prepare(outfits[:60], {"test": outfits[60:]}, items, vocab, cfg, seed=0)
    names = FEATURE_SETS["full"]
    y = np.array([e["label"] for e in data["train_examples"]])
    model = StandardizedLogistic(1.0).fit(to_matrix(data["train_rows"], names), y)
    test = data["eval"]["test"]
    auc = roc_auc_score([e["label"] for e in test["examples"]], model.decision(to_matrix(test["rows"], names)))
    assert auc > 0.7


def test_weighted_auc_batch_matches_sklearn():
    rng = np.random.default_rng(0)
    labels = rng.integers(0, 2, 200)
    scores = rng.integers(0, 10, 200).astype(float)  # many ties
    weights = rng.integers(0, 3, size=(5, 200)).astype(float)
    batch = weighted_auc_batch(labels, scores, weights)
    for row, value in zip(weights, batch):
        assert value == pytest.approx(roc_auc_score(labels, scores, sample_weight=row))


def test_fitb_tie_credit():
    assert fitb_credit([1, 0, 0, 0]) == 1.0
    assert fitb_credit([1, 1, 0, 0]) == 0.5
    assert fitb_credit([0, 0, 0, 0]) == 0.25
    assert fitb_credit([0, 2, 0, 0]) == 0.0


def test_engine_port_matches_hand_computed_dart_case():
    # Same case was scored by the real Dart OutfitEngine (bin/engine_eval.dart) -> 20.
    pieces = [
        {"category": "tops", "color": "navy", "style": "casual"},
        {"category": "bottoms", "color": "beige", "style": ""},
        {"category": "shoes", "color": "red", "style": "business"},
        {"category": "outerwear", "color": "green", "style": None},
    ]
    assert engine_port_score(pieces, "casual", "winter") == 20
