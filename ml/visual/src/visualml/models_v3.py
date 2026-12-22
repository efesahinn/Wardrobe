"""v3 compatibility heads: image embedding + optional explicit colour and metadata.

Inputs per item (any subset can be switched off):
* `emb`   frozen encoder embedding (image, or text for the text-embedding run)
* `colz`  standardized colour vector (color.py), and `colraw` the raw one used
          to compute explicit PAIR colour relations
* `fine`, `cword`  metadata ids: Polyvore fine category and a colour word
          parsed from the item's title / product slug
* `slot`  app slot (always on; it is what the app knows for sure)

Explicit pair colour relations (computed, not learned): dominant-colour
distance, closest shared colour, lightness contrast, chroma-weighted hue
agreement (positive = analogous, negative = complementary), joint chroma,
both-neutral / one-neutral, joint and different texture. The heads see these
values and learn from data which of them matter; nothing is hard-coded as
good or bad.

set_pool: item MLP -> masked mean + max, plus mean / min / max of the pair
colour relations -> MLP.  pairwise: MLP over every pair (product, absolute
difference, pair colour relations) -> mean over pairs.
"""

from __future__ import annotations

import torch
from torch import nn

from .color import INDEX as C

PAIR_COLOR_DIM = 9


def pair_color_features(c: torch.Tensor) -> torch.Tensor:
    """c: raw colour vectors [B, N, 27] -> pair features [B, N, N, 9]."""
    def take(name):
        return c[..., C[name]]

    dom1 = torch.stack([take("dom1_L"), take("dom1_a"), take("dom1_b")], -1)
    dom2 = torch.stack([take("dom2_L"), take("dom2_a"), take("dom2_b")], -1)
    d11 = torch.cdist(dom1, dom1)
    d12 = torch.cdist(dom1, dom2)
    d22 = torch.cdist(dom2, dom2)
    dmin = torch.minimum(torch.minimum(d11, d12), torch.minimum(d12.transpose(1, 2), d22))
    L = take("L_mean")
    dL = (L.unsqueeze(2) - L.unsqueeze(1)).abs()
    hc, hs, conc, chroma = take("hue_cos"), take("hue_sin"), take("hue_concentration"), take("C_mean")
    cos_dh = hc.unsqueeze(2) * hc.unsqueeze(1) + hs.unsqueeze(2) * hs.unsqueeze(1)
    weight = torch.minimum(conc.unsqueeze(2), conc.unsqueeze(1)) * (torch.minimum(chroma.unsqueeze(2), chroma.unsqueeze(1)) / 50.0).clamp(max=1.0)
    nf = take("neutral_frac")
    tex = take("texture")
    feats = [d11 / 100.0, dmin / 100.0, dL / 100.0, cos_dh * weight,
             (chroma.unsqueeze(2) * chroma.unsqueeze(1) / 2500.0).clamp(max=4.0),
             nf.unsqueeze(2) * nf.unsqueeze(1), (nf.unsqueeze(2) - nf.unsqueeze(1)).abs(),
             tex.unsqueeze(2) * tex.unsqueeze(1) * 10.0, (tex.unsqueeze(2) - tex.unsqueeze(1)).abs() * 10.0]
    return torch.stack(feats, -1)


class ItemEncoderV3(nn.Module):
    def __init__(self, emb_dim: int, d: int, n_slots: int, n_fine: int, n_cword: int, use_emb: bool, use_color: bool,
                 use_meta: bool, color_dim: int, dropout: float):
        super().__init__()
        self.use_emb, self.use_color, self.use_meta = use_emb, use_color, use_meta
        self.slot = nn.Embedding(n_slots + 1, d, padding_idx=0)
        if use_emb:
            self.emb = nn.Sequential(nn.LayerNorm(emb_dim), nn.Linear(emb_dim, d))
        if use_color:
            self.color = nn.Linear(color_dim, d)
        if use_meta:
            self.fine = nn.Embedding(n_fine + 1, d, padding_idx=0)
            self.cword = nn.Embedding(n_cword + 1, d, padding_idx=0)
        self.mlp = nn.Sequential(nn.GELU(), nn.Dropout(dropout), nn.Linear(d, d), nn.LayerNorm(d))

    def forward(self, b: dict) -> torch.Tensor:
        h = self.slot(b["slot"])
        if self.use_emb:
            h = h + self.emb(b["emb"])
        if self.use_color:
            h = h + self.color(b["colz"])
        if self.use_meta:
            h = h + self.fine(b["fine"]) + self.cword(b["cword"])
        return self.mlp(h)


class CompatV3(nn.Module):
    def __init__(self, head: str, emb_dim: int, n_slots: int, n_fine: int, n_cword: int, use_emb=True, use_color=False,
                 use_meta=False, color_dim: int = 27, d: int = 256, dropout: float = 0.1):
        super().__init__()
        if head not in ("set_pool", "pairwise"):
            raise ValueError(head)
        self.head, self.use_color = head, use_color
        self.config = dict(head=head, emb_dim=emb_dim, n_slots=n_slots, n_fine=n_fine, n_cword=n_cword, use_emb=use_emb,
                           use_color=use_color, use_meta=use_meta, color_dim=color_dim, d=d, dropout=dropout)
        self.items = ItemEncoderV3(emb_dim, d, n_slots, n_fine, n_cword, use_emb, use_color, use_meta, color_dim, dropout)
        extra = PAIR_COLOR_DIM if use_color else 0
        if head == "set_pool":
            self.out = nn.Sequential(nn.Linear(2 * d + 3 * extra, d), nn.GELU(), nn.Dropout(dropout), nn.Linear(d, 1))
        else:
            self.pair = nn.Sequential(nn.Linear(2 * d + extra, d), nn.GELU(), nn.Dropout(dropout), nn.Linear(d, 1))

    def forward(self, b: dict) -> torch.Tensor:
        m = b["mask"]
        h = self.items(b)
        n = h.shape[1]
        upper = torch.triu(torch.ones(n, n, dtype=torch.bool, device=h.device), diagonal=1)
        valid = (m.unsqueeze(2) & m.unsqueeze(1)) & upper
        pc = pair_color_features(b["colraw"]) if self.use_color else None
        if self.head == "set_pool":
            mask = m.unsqueeze(-1).to(h.dtype)
            parts = [(h * mask).sum(1) / mask.sum(1).clamp(min=1.0), h.masked_fill(~m.unsqueeze(-1), -1e4).max(1).values]
            if pc is not None:
                v = valid.unsqueeze(-1)
                count = v.sum((1, 2)).clamp(min=1)
                parts += [(pc * v).sum((1, 2)) / count,
                          pc.masked_fill(~v, 1e4).amin((1, 2)), pc.masked_fill(~v, -1e4).amax((1, 2))]
            return self.out(torch.cat(parts, -1)).squeeze(-1)
        hi, hj = h.unsqueeze(2).expand(-1, n, n, -1), h.unsqueeze(1).expand(-1, n, n, -1)
        z = [hi * hj, (hi - hj).abs()]
        if pc is not None:
            z.append(pc)
        scores = self.pair(torch.cat(z, -1)).squeeze(-1)
        w = valid.to(scores.dtype)
        return (scores * w).sum((1, 2)) / w.sum((1, 2)).clamp(min=1.0)
