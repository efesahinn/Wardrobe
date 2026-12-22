import pytest
import torch

pytest.importorskip("onnxruntime")


def test_head_export_matches_pytorch(tmp_path):
    from visualml.export_onnx import export_head
    from visualml.models import build_head

    torch.manual_seed(0)
    cfg = {"d_model": 32, "dropout": 0.0, "transformer_layers": 1, "transformer_heads": 4}
    for name in ("set_pool", "pairwise"):
        model = build_head(name, 24, 5, cfg)
        info = export_head(model, 24, 5, tmp_path / f"{name}.onnx")
        assert info["max_abs_logit_difference_vs_pytorch_for_2_to_5_items"] < 1e-4
