"""End-to-end v3 pipeline on the SYNTHETIC fixture: extraction (with a fake
encoder), cleaning, segments, evaluation sets and one short training run.
Proves the code paths run; says nothing about fashion."""

import json

import numpy as np


class FakeSession:
    def run(self, _, feeds):
        x = feeds["image"]
        v = np.concatenate([x.mean((2, 3)), x.std((2, 3))], 1)
        v = np.tile(v, (1, 86))[:, :512].astype(np.float32)
        return [v / np.linalg.norm(v, axis=1, keepdims=True)]


def test_v3_end_to_end(synthetic_polyvore, isolated_dirs, monkeypatch):
    from visualml import extract_features, polyvore_v3
    from visualml.train_v3 import RunConfig, train_run

    out = isolated_dirs / "features"
    out.mkdir()
    wanted = extract_features.wanted_items(synthetic_polyvore, "disjoint", out / "wanted.json")
    for split in ("train", "valid", "test"):
        assert extract_features.run_split(split, synthetic_polyvore, "disjoint", wanted[split], FakeSession(), out, 50, lambda m: None)
    extract_features.merge(out, ["train", "valid", "test"], {"encoder_id": "fake"})
    items = json.loads((out / "items.json").read_text())
    assert len(items["failed"]) == 1  # the deliberately broken image

    monkeypatch.setattr(polyvore_v3, "WORK", isolated_dirs / "cache" / "v3")
    polyvore_v3.WORK.mkdir(parents=True)
    polyvore_v3.prepare(out, synthetic_polyvore, publish=False, log=lambda m: None)
    manifest = json.loads((polyvore_v3.WORK / "manifest.json").read_text())
    assert set(manifest["splits"]) == {"train", "valid", "test"}
    assert all(o not in manifest["splits"]["test"] for o in manifest["seen_garment_test"])
    ctx = polyvore_v3.Context("image")
    examples, fitb = ctx.evalsets["valid"]
    assert examples and fitb["slot"]
    model, info = train_run(RunConfig(use_color=True, use_meta=True, max_epochs=2, patience=1), ctx.store, ctx.outfits["train"],
                            ctx.pools["train"], ctx.forbidden, ctx.group_of, polyvore_v3.make_val_eval(ctx), log=lambda m: None)
    assert info["best_epoch"] >= 0 and np.isfinite(info["best_val_selection"])
