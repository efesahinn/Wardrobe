"""Checks on the committed artifacts (skipped until the pipeline has run)."""

import json

import pytest

from src.common import ARTIFACTS_DIR
from src.scorer import ALL_FEATURES, CompatibilityScorer

MODEL = ARTIFACTS_DIR / "model_v1.json"
PARITY = ARTIFACTS_DIR / "parity_examples.json"
pytestmark = pytest.mark.skipif(not MODEL.exists(), reason="run python -m src.run_pipeline first")

REQUIRED_KEYS = {
    "schema_version", "model_version", "training_dataset_description", "feature_names", "feature_order",
    "normalization_vocabulary", "model_parameters", "compatibility_tables", "model_metadata", "missing_value_handling",
}


@pytest.fixture(scope="module")
def model():
    return json.loads(MODEL.read_text(encoding="utf-8"))


def test_model_schema(model):
    assert REQUIRED_KEYS <= set(model)
    assert model["schema_version"] == "wardrobe-compat/1"
    order = model["feature_order"]
    assert set(order) <= set(ALL_FEATURES)
    params = model["model_parameters"]
    assert len(params["coefficients"]) == len(params["feature_means"]) == len(params["feature_scales"]) == len(order)
    assert all(s > 0 for s in params["feature_scales"])
    for table in model["compatibility_tables"].values():
        n = len(table["keys"])
        assert len(table["matrix"]) == n and all(len(r) == n for r in table["matrix"])
        assert all(table["matrix"][i][j] == table["matrix"][j][i] for i in range(n) for j in range(n))


def test_model_uses_only_wardrobe_fields(model):
    vocab = model["normalization_vocabulary"]
    assert set(vocab["scored_categories"]) | set(vocab["ignored_categories"]) == {
        "tops", "bottoms", "dresses", "outerwear", "shoes", "accessories"}
    assert vocab["subtype_source_fields"] == ["subcategory", "name"]
    assert not model["training_dataset_description"]["commercial_use_allowed"]


def test_model_is_small():
    assert MODEL.stat().st_size < 150 * 1024


def test_python_reproduces_parity_file(model):
    parity = json.loads(PARITY.read_text(encoding="utf-8"))
    scorer = CompatibilityScorer(model)
    assert parity["model_version"] == model["model_version"]
    for example in parity["examples"]:
        expected = example["expected"]
        if "error" in expected:
            with pytest.raises(ValueError):
                scorer.score(example["items"])
            continue
        result = scorer.score(example["items"])
        assert result["normalized"] == expected["normalized"]
        assert result["logit"] == pytest.approx(expected["logit"], abs=parity["tolerance"])
        assert result["score"] == pytest.approx(expected["score"], abs=parity["tolerance"])


def test_parity_file_contains_no_dataset_rows():
    text = PARITY.read_text(encoding="utf-8")
    assert "fs_F_" not in text and "fs_M_" not in text and "fs_C_" not in text


def test_reordering_items_does_not_change_score(model):
    scorer = CompatibilityScorer(model)
    items = [
        {"category": "tops", "color": "White", "style": "Casual", "subcategory": "T-Shirt"},
        {"category": "bottoms", "color": "Blue", "subcategory": "Jeans"},
        {"category": "shoes", "color": "White", "subcategory": "Sneakers"},
        {"category": "outerwear", "color": "Navy", "subcategory": "Coat"},
    ]
    assert scorer.score(items)["logit"] == scorer.score(items[::-1])["logit"]
