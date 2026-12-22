import pytest
import torch

from visualml.models import HEADS, build_head

CFG = {"d_model": 32, "dropout": 0.0, "transformer_layers": 1, "transformer_heads": 4}


@pytest.mark.parametrize("name", sorted(HEADS))
def test_heads_are_permutation_invariant_and_ignore_padding(name):
    torch.manual_seed(0)
    model = build_head(name, 16, 5, CFG).eval()
    x, c = torch.randn(2, 4, 16), torch.tensor([[1, 2, 5, 4], [3, 5, 4, 1]])
    m = torch.ones(2, 4, dtype=torch.bool)
    with torch.inference_mode():
        base = model(x, c, m)
        perm = torch.tensor([2, 0, 3, 1])
        assert torch.allclose(base, model(x[:, perm], c[:, perm], m[:, perm]), atol=1e-5)
        padded_x = torch.cat([x, torch.randn(2, 2, 16)], dim=1)
        padded_c = torch.cat([c, torch.zeros(2, 2, dtype=torch.long)], dim=1)
        padded_m = torch.cat([m, torch.zeros(2, 2, dtype=torch.bool)], dim=1)
        assert torch.allclose(base, model(padded_x, padded_c, padded_m), atol=1e-5)


@pytest.mark.parametrize("name", sorted(HEADS))
def test_heads_accept_two_to_five_items(name):
    model = build_head(name, 8, 5, CFG).eval()
    for n in (2, 3, 4, 5):
        with torch.inference_mode():
            out = model(torch.randn(3, n, 8), torch.randint(1, 6, (3, n)), torch.ones(3, n, dtype=torch.bool))
        assert out.shape == (3,) and torch.isfinite(out).all()
