"""Unit tests for the v3 components (synthetic data only)."""

import json

import numpy as np
import pytest
import torch

from visualml.clean_splits import build_manifest, candidate_pairs, garment_groups, popcount64
from visualml.color import DIM, FEATURE_NAMES, color_features, srgb_to_lab
from visualml.models_v3 import CompatV3, pair_color_features
from visualml.segments import SegmentLabeler
from visualml.swaps import SwapPools, build_eval, build_fitb_v3, item_info, make_swap
from visualml.train_v3 import loss_fn, sampling_weights


def _square(colour, background=(255, 255, 255)):
    sq = np.full((224, 224, 3), background, np.uint8)
    sq[40:180, 60:160] = colour
    return sq


def test_lab_reference_values():
    lab = srgb_to_lab(np.array([[255, 255, 255], [0, 0, 0], [255, 0, 0]], dtype=np.uint8))
    assert np.allclose(lab[0], [100, 0, 0], atol=0.5)
    assert np.allclose(lab[1], [0, 0, 0], atol=0.5)
    assert np.allclose(lab[2], [53.2, 80.1, 67.2], atol=1.0)


def test_colour_features_neutral_vs_chromatic_and_white_garment():
    assert len(FEATURE_NAMES) == DIM
    grey = dict(zip(FEATURE_NAMES, color_features(_square((128, 128, 128)))))
    navy = dict(zip(FEATURE_NAMES, color_features(_square((20, 30, 120)))))
    white = dict(zip(FEATURE_NAMES, color_features(_square((255, 255, 255)))))
    assert grey["neutral_frac"] == 1.0 and grey["hue_cos"] == 0.0 and grey["hue_sin"] == 0.0
    assert navy["neutral_frac"] == 0.0 and navy["C_mean"] > 30 and navy["dom1_b"] < -20
    assert white["low_mask"] == 1.0  # white garment on white background falls back to the centre


def test_popcount_and_band_candidates():
    x = np.array([0, 1, 3, (1 << 63) + 1], dtype=np.uint64)
    assert popcount64(x).tolist() == [0, 1, 2, 2]
    h = np.array([0b0, 0b1, 0b111111, (1 << 40)], dtype=np.uint64)
    pairs = candidate_pairs(h, max_hamming=1)
    assert (0, 1) in pairs and (0, 2) not in pairs


def test_garment_groups_join_ids_bytes_and_verified_near_duplicates():
    ids = ["a", "a", "b", "c", "d"]
    sha = ["s1", "s1", "s2", "s2", "s3"]
    dhash = np.array([1, 1, 2, 2, 2], dtype=np.uint64)
    thumbs = np.zeros((5, 16, 16, 3), np.uint8)
    thumbs[4] = 200  # same hash as b/c but a very different image: a collision
    vectors = np.eye(5, dtype=np.float32)
    vectors[3] = vectors[2]
    groups, stats, _ = garment_groups(ids, sha, dhash, thumbs, vectors, {"max_hamming": 0, "max_thumb_mae": 6, "min_cosine": 0.95})
    assert groups[0] == groups[1] and groups[2] == groups[3] and groups[4] != groups[2]
    assert stats["hash_collision_exact"] >= 1


def test_manifest_removes_leaky_evaluation_outfits_and_moves_minority():
    outfits = {"train": [("t1", ["x", "y"])], "valid": [("v1", ["x", "z"]), ("v2", ["p", "q"])],
               "test": [("s1", ["y", "w"]), ("s2", ["m", "n"]), ("s3", ["k", "l"]), ("s4", ["k", "o"])]}
    group = {split: {i: i for _, items in rows for i in items} for split, rows in outfits.items()}
    segments = {o: {"segment": "womenswear"} for o in ("t1", "v1", "v2", "s1", "s2")}
    segments.update({"s3": {"segment": "menswear"}, "s4": {"segment": "womenswear"}})
    m = build_manifest(outfits, group, segments, move_fraction=1.0)
    assert m["splits"]["valid"] == ["v2", "s3"]
    assert "s1" in m["seen_garment_test"] and "s1" not in m["splits"]["test"]
    assert "s4" not in m["splits"]["test"]  # shares garment k with the moved minority outfit
    assert m["splits"]["test"] == ["s2"]


def test_segment_rules_use_taxonomy_not_photos(tmp_path):
    csv = tmp_path / "categories.csv"
    csv.write_text("3,dress,all-body\n27,jeans,bottoms\n278,male jeans,bottoms\n275,male T-shirt,tops\n49,sneakers,shoes\n")
    meta = {"d": {"category_id": "3"}, "j": {"category_id": "27", "catgeories": ["Women's Fashion", "Clothing"]},
            "mj": {"category_id": "278"}, "mt": {"category_id": "275"}, "s": {"category_id": "49"}, "uj": {"category_id": "27"}}
    lab = SegmentLabeler(meta, csv, {"o": {"title": "men's weekend"}})
    assert lab.outfit("o", ["mt", "mj", "s"])["segment"] == "menswear"
    assert lab.outfit("o", ["mt", "mj"])["confidence"] == "confirmed"
    assert lab.outfit("o", ["mt", "j", "s"])["segment"] == "mixed"
    assert lab.outfit("o", ["d", "s"])["segment"] == "womenswear"
    neutral = lab.outfit("o", ["uj", "s"])
    assert neutral["segment"] == "neutral" and neutral["male_text"] is True  # words are recorded, never used to label


def _info():
    ids, slot, fine, group, colour, text = [], {}, {}, {}, {}, {}
    rng = np.random.default_rng(0)
    for k in range(60):
        for s, f in (("tops", "11"), ("bottoms", "27"), ("shoes", "49" if k % 2 else "43")):
            i = f"{s}{k}"
            ids.append(i)
            slot[i], fine[i], group[i] = s, f, len(ids)
            c = np.zeros(27, np.float32)
            c[14:17] = rng.uniform([10, -60, -60], [90, 60, 60])
            colour[i], text[i] = c, ""
    info = item_info(ids, slot, fine, group, colour, text)
    outfits = [(f"o{k}", [f"tops{k}", f"bottoms{k}", f"shoes{k}"]) for k in range(60)]
    return info, outfits


def test_swaps_respect_their_definitions():
    info, outfits = _info()
    pools = SwapPools.build(info, outfits)
    forbidden = {frozenset(i) for _, i in outfits}
    rng = np.random.default_rng(1)
    for _ in range(50):
        oid, items = outfits[int(rng.integers(60))]
        s = make_swap("color_changed", oid, tuple(items), pools, rng, forbidden)
        if s:
            [(a, b)] = [(a, b) for a, b in zip(items, s.items) if a != b]
            assert info[a].fine == info[b].fine and np.linalg.norm(info[a].dom - info[b].dom) >= 40
        t = make_swap("type_swap", oid, tuple(items), pools, rng, forbidden)
        if t:
            [(a, b)] = [(a, b) for a, b in zip(items, t.items) if a != b]
            assert info[a].slot == info[b].slot and info[a].fine != info[b].fine
        f = make_swap("formality_swap", oid, tuple(items), pools, rng, forbidden)
        if f:
            [(a, b)] = [(a, b) for a, b in zip(items, f.items) if a != b]
            assert {info[a].formality, info[b].formality} == {"formal", "athletic"}
    ex = build_eval(outfits, pools, ("random_all", "same_fine"), 3, forbidden)
    assert all(frozenset(e.items) not in forbidden for e in ex if e.label == 0)
    qs = build_fitb_v3(outfits, pools, "color", 4)
    for q in qs:
        answer = info[q.candidates[q.correct]]
        assert all(info[c].fine == answer.fine for c in q.candidates)


@pytest.mark.parametrize("head", ["set_pool", "pairwise"])
@pytest.mark.parametrize("flags", [(True, False, False), (True, True, True), (False, True, False)])
def test_v3_heads_are_order_free_and_padding_safe(head, flags):
    torch.manual_seed(0)
    use_emb, use_color, use_meta = flags
    model = CompatV3(head, 16, 5, 10, 6, use_emb, use_color, use_meta, 27, d=32, dropout=0.0).eval()
    b = {"emb": torch.randn(2, 4, 16), "colz": torch.randn(2, 4, 27), "colraw": torch.rand(2, 4, 27) * 50,
         "fine": torch.randint(1, 11, (2, 4)), "cword": torch.randint(1, 7, (2, 4)), "slot": torch.tensor([[1, 2, 5, 4], [3, 5, 4, 1]]),
         "mask": torch.ones(2, 4, dtype=torch.bool)}
    perm = torch.tensor([2, 0, 3, 1])
    with torch.inference_mode():
        base = model(b)
        assert torch.allclose(base, model({k: v[:, perm] for k, v in b.items()}), atol=1e-4)
        padded = {k: torch.cat([v, torch.zeros_like(v[:, :1])], 1) for k, v in b.items()}
        padded["mask"] = torch.cat([b["mask"], torch.zeros(2, 1, dtype=torch.bool)], 1)
        assert torch.allclose(base, model(padded), atol=1e-4)
    assert pair_color_features(b["colraw"]).shape == (2, 4, 4, 9)


def test_losses_and_sampling_weights():
    logits = torch.tensor([2.0, 0.0, -1.0, 1.0, 1.5], requires_grad=True)
    labels = torch.tensor([1.0, 0.0, 0.0, 0.0, 1.0])
    anchor = torch.tensor([0, 0, 0, 4, 4])
    groups = [(0, 3), (3, 5)]
    for kind in ("bce", "rank", "combined", "listwise"):
        value = loss_fn(kind, logits, labels, anchor, groups)
        assert torch.isfinite(value) and value.item() > 0
    w = sampling_weights(["a", "b", "c", "d"], {"a": "x", "b": "x", "c": "x", "d": "y"}, "balanced")
    assert np.isclose(w[3], 0.5) and np.isclose(w[:3].sum(), 0.5)
    m = sampling_weights(["a", "b", "c", "d"], {"a": "x", "b": "x", "c": "x", "d": "y"}, "moderate")
    assert m[3] > m[0] and m[3] < 0.5
    assert sampling_weights(["a"], {"a": "x"}, "natural") is None


def test_v3_head_export_matches_pytorch_for_2_to_5_items(tmp_path):
    pytest.importorskip("onnxruntime")
    import onnxruntime as ort

    from visualml.export_v3 import HeadForExport

    torch.manual_seed(0)
    model = CompatV3("pairwise", 16, 5, 10, 6, True, False, False, 27, d=32, dropout=0.0).eval()
    wrapped = HeadForExport(model).eval()
    x, s = torch.randn(2, 4, 16), torch.tensor([[1, 2, 5, 4], [3, 5, 0, 0]])
    path = tmp_path / "head.onnx"
    torch.onnx.export(wrapped, (x, s, s > 0), str(path), input_names=["items", "slots", "mask"], output_names=["logit"],
                      dynamic_axes={"items": {0: "b", 1: "n"}, "slots": {0: "b", 1: "n"}, "mask": {0: "b", 1: "n"}, "logit": {0: "b"}},
                      opset_version=17, dynamo=False)
    sess = ort.InferenceSession(str(path), providers=["CPUExecutionProvider"])
    for n in (2, 3, 4, 5):
        xi, si = torch.randn(3, n, 16), torch.randint(1, 6, (3, n))
        with torch.inference_mode():
            want = wrapped(xi, si, si > 0).numpy()
        got = sess.run(None, {"items": xi.numpy(), "slots": si.numpy(), "mask": (si > 0).numpy()})[0]
        assert np.abs(want - got).max() < 1e-4
