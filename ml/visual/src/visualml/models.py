"""Compatibility heads over frozen item embeddings.

All heads take x [B, N, D] (item embeddings), c [B, N] (slot ids, 0 = padding)
and m [B, N] (True for real items) and return one logit per outfit. Every head
is permutation-invariant and accepts any N >= 2, so a 2-, 3- or 4-item outfit
uses the same weights.

* SetPoolHead       category-aware item MLP, masked mean + max pooling, MLP.
* PairwiseHead      category-aware item projection, then an MLP over every item
                    pair (product and absolute difference); the outfit score is
                    the mean pair score. Explicit pair interactions.
* SetTransformerHead  two self-attention layers with a learned summary token,
                    no positional encoding. Only kept if it beats the simpler
                    heads on validation data.
"""

from __future__ import annotations

import torch
from torch import nn


class ItemEncoder(nn.Module):
    def __init__(self, in_dim: int, d: int, n_slots: int, dropout: float):
        super().__init__()
        self.norm = nn.LayerNorm(in_dim)
        self.proj = nn.Linear(in_dim, d)
        self.slot = nn.Embedding(n_slots + 1, d, padding_idx=0)
        self.mlp = nn.Sequential(nn.GELU(), nn.Dropout(dropout), nn.Linear(d, d), nn.LayerNorm(d))

    def forward(self, x, c):
        return self.mlp(self.proj(self.norm(x)) + self.slot(c))


class SetPoolHead(nn.Module):
    name = "set_pool"

    def __init__(self, in_dim: int, n_slots: int, d: int = 256, dropout: float = 0.1):
        super().__init__()
        self.items = ItemEncoder(in_dim, d, n_slots, dropout)
        self.out = nn.Sequential(nn.Linear(2 * d, d), nn.GELU(), nn.Dropout(dropout), nn.Linear(d, 1))

    def forward(self, x, c, m):
        h = self.items(x, c)
        mask = m.unsqueeze(-1).to(h.dtype)
        mean = (h * mask).sum(1) / mask.sum(1).clamp(min=1.0)
        neg_inf = torch.finfo(h.dtype).min
        maxed = h.masked_fill(~m.unsqueeze(-1), neg_inf).max(1).values
        return self.out(torch.cat([mean, maxed], dim=-1)).squeeze(-1)


class PairwiseHead(nn.Module):
    name = "pairwise"

    def __init__(self, in_dim: int, n_slots: int, d: int = 256, dropout: float = 0.1):
        super().__init__()
        self.items = ItemEncoder(in_dim, d, n_slots, dropout)
        self.pair = nn.Sequential(nn.Linear(2 * d, d), nn.GELU(), nn.Dropout(dropout), nn.Linear(d, 1))

    def forward(self, x, c, m):
        h = self.items(x, c)
        n = h.shape[1]
        hi, hj = h.unsqueeze(2).expand(-1, n, n, -1), h.unsqueeze(1).expand(-1, n, n, -1)
        scores = self.pair(torch.cat([hi * hj, (hi - hj).abs()], dim=-1)).squeeze(-1)  # [B, N, N], symmetric
        upper = torch.triu(torch.ones(n, n, dtype=torch.bool, device=h.device), diagonal=1)
        valid = (m.unsqueeze(2) & m.unsqueeze(1)) & upper
        weights = valid.to(scores.dtype)
        return (scores * weights).sum((1, 2)) / weights.sum((1, 2)).clamp(min=1.0)


class SetTransformerHead(nn.Module):
    name = "set_transformer"

    def __init__(self, in_dim: int, n_slots: int, d: int = 256, dropout: float = 0.1, layers: int = 2, heads: int = 4):
        super().__init__()
        self.items = ItemEncoder(in_dim, d, n_slots, dropout)
        self.summary = nn.Parameter(torch.zeros(1, 1, d))
        layer = nn.TransformerEncoderLayer(d, heads, dim_feedforward=2 * d, dropout=dropout, batch_first=True,
                                           activation="gelu", norm_first=True)
        self.encoder = nn.TransformerEncoder(layer, layers, enable_nested_tensor=False)
        self.out = nn.Linear(d, 1)

    def forward(self, x, c, m):
        h = self.items(x, c)
        tokens = torch.cat([self.summary.expand(h.shape[0], -1, -1), h], dim=1)
        pad = torch.cat([torch.zeros_like(m[:, :1]), ~m], dim=1)
        return self.out(self.encoder(tokens, src_key_padding_mask=pad)[:, 0]).squeeze(-1)


HEADS = {cls.name: cls for cls in (SetPoolHead, PairwiseHead, SetTransformerHead)}


def build_head(name: str, in_dim: int, n_slots: int, cfg: dict) -> nn.Module:
    if name == "set_transformer":
        return SetTransformerHead(in_dim, n_slots, cfg["d_model"], cfg["dropout"], cfg["transformer_layers"], cfg["transformer_heads"])
    return HEADS[name](in_dim, n_slots, cfg["d_model"], cfg["dropout"])


def parameter_count(model: nn.Module) -> int:
    return sum(p.numel() for p in model.parameters())
