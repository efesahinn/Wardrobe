"""End-to-end tests on a SYNTHETIC Polyvore-format fixture.

The fixture uses coloured shapes, not garments. Passing these tests shows the
code runs; it does not show anything about real fashion compatibility.
"""

import json

import numpy as np
import pytest

from visualml.polyvore import ParquetImageStore, PolyvoreDataset, SchemaError, _detect
from visualml.polyvore_tasks import app_shape_outfits, official_questions, project_app_shape


def test_loader_reads_outfits_questions_and_parquet_schema(synthetic_polyvore):
    ds = PolyvoreDataset.open(synthetic_polyvore)
    outfits = ds.outfits("train")
    assert len(outfits) == 60
    compat = ds.compatibility("test")
    assert {q.label for q in compat} == {0, 1}
    fitb = ds.fitb("valid")
    assert all(q.answer_ids[q.correct_index] not in q.question_ids for q in fitb)
    store = ds.image_store("train")
    assert isinstance(store, ParquetImageStore)
    described = store.describe()
    assert described["id_column"] == "item_id" and described["image_column"] == "image"
    ids = store.item_ids()
    assert len(ids) == len({i for o in outfits for i in o.item_ids})
    first_id, data = next(store.iter_images({ids[0]}))
    assert first_id == ids[0] and data[:2] == b"\xff\xd8"  # JPEG


def test_schema_detection_reports_unknown_layout():
    import pyarrow as pa

    with pytest.raises(SchemaError):
        _detect(pa.schema([("text", pa.string()), ("count", pa.int64())]))
    layout = _detect(pa.schema([("outfit", pa.string()), ("item_ids", pa.list_(pa.string())),
                                ("images", pa.list_(pa.struct([("bytes", pa.binary()), ("path", pa.string())])))]))
    assert layout[0] == "outfit_rows" and layout[1] == "item_ids"


def test_app_shape_projection_rules(synthetic_polyvore):
    ds = PolyvoreDataset.open(synthetic_polyvore)
    kept, info = app_shape_outfits(ds, "train")
    for outfit in kept:
        slots = [ds.semantic(i) for i in outfit.items]
        assert slots.count("shoes") == 1 and "bags" not in slots
        assert ("all-body" in slots) != ("tops" in slots and "bottoms" in slots)
    items, reason, _ = project_app_shape(ds, [o for o in ds.outfits("train")][0].item_ids[1:2])
    assert items is None and reason is not None


def test_official_questions_keep_order(synthetic_polyvore):
    ds = PolyvoreDataset.open(synthetic_polyvore)
    examples, questions = official_questions(ds, "test")
    assert len(examples) == 40 and len(questions) == 20
    assert all(0 <= q.correct < len(q.candidates) for q in questions)


def test_pickles_are_never_opened(synthetic_polyvore, monkeypatch):
    import pickle

    def refuse(*args, **kwargs):
        raise AssertionError("pickle must not be loaded")

    monkeypatch.setattr(pickle, "load", refuse)
    monkeypatch.setattr(pickle, "loads", refuse)
    ds = PolyvoreDataset.open(synthetic_polyvore)
    ds.outfits("train"), ds.compatibility("train"), ds.fitb("train")


def test_audit_runs_and_finds_the_broken_image(synthetic_polyvore, isolated_dirs):
    from visualml import audit

    out = isolated_dirs / "audit.json"
    audit.main(["--data", str(synthetic_polyvore), "--images", "--sample", "4", "--out", str(out)])
    report = json.loads(out.read_text())
    structure = report["structure"]
    assert structure["cross_split_overlap"]["test&train"]["item_ids"] == 0
    assert structure["splits"]["train"]["unique_items"] > 0
    assert report["images"]["splits"]["test"]["failures"].get("decode_error") == 1
    assert (isolated_dirs / "cache" / "audit" / "polyvore_disjoint_test_sample.png").exists()


def test_experiment_end_to_end_with_colour_histogram_encoder(synthetic_polyvore, isolated_dirs, monkeypatch):
    from visualml import polyvore_experiment
    from visualml.common import visual_config

    cfg = visual_config()
    cfg["head"].update(max_epochs=3, patience=2, d_model=16, seeds=[0])
    cfg["bootstrap_resamples"] = 20
    monkeypatch.setattr(polyvore_experiment, "visual_config", lambda: cfg)
    out_dir = isolated_dirs / "results"
    polyvore_experiment.main(["--data", str(synthetic_polyvore), "--task", "both", "--encoder", "colorhist-v1",
                              "--heads", "set_pool,pairwise", "--out-dir", str(out_dir), "--threads", "1"])
    for task in ("app_shape", "official"):
        result = json.loads((out_dir / f"polyvore_disjoint_{task}.json").read_text())
        assert result["chosen_head"] in ("set_pool", "pairwise")
        headline = result["test_headline"]
        assert {"head", "baseline:metadata_pmi_lr", "control:category_only", "control:shuffled_labels"} <= set(headline)
        assert 0.0 <= headline["head"]["auc"] <= 1.0
        assert result["notes"]["image_failures"] == 1  # the deliberately broken test image
    manifest = json.loads(next((isolated_dirs / "cache" / "embeddings").glob("*/manifest.json")).read_text())
    assert manifest["preprocess_id"] == "pad-white-224-bicubic-v1"
    assert len(manifest["failures"]) == 1
