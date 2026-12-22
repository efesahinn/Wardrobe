"""Explicit garment colour features (numpy only, runs where the images are).

CLIP embeddings are not guaranteed to encode fine colour relations, so every
item also gets a small, interpretable colour vector computed from its
preprocessed 224 x 224 square (white padding):

* garment mask: pixels that are not near-white background. White garments
  on white backgrounds leave almost no mask; then the central region is used
  and `low_mask` is set.
* CIELAB statistics (D65): mean / spread of lightness, a*, b*, chroma, a
  chroma-weighted hue direction and its concentration;
* neutral / dark / light shares;
* two dominant colours (deterministic 3-means in Lab) with their weights;
* palette complexity (hue bins with at least 5% of the chromatic mass, hue
  entropy);
* pattern / texture proxies (lightness gradient energy, colour spread, share
  of pixels far from the dominant colour).

No colour-theory rule is hard-coded as "good" or "bad": the features are
inputs, and the model learns from data which relations matter.
"""

from __future__ import annotations

import numpy as np

FEATURE_NAMES = [
    "mask_frac", "low_mask",
    "L_mean", "L_std", "a_mean", "b_mean", "C_mean", "C_std",
    "hue_cos", "hue_sin", "hue_concentration",
    "neutral_frac", "dark_frac", "light_frac",
    "dom1_L", "dom1_a", "dom1_b", "dom1_w",
    "dom2_L", "dom2_a", "dom2_b", "dom2_w",
    "hue_bins", "hue_entropy",
    "texture", "spread", "off_dominant_frac",
]
INDEX = {name: i for i, name in enumerate(FEATURE_NAMES)}
DIM = len(FEATURE_NAMES)

_LIN = np.array([(c / 255.0) / 12.92 if c / 255.0 <= 0.04045 else (((c / 255.0) + 0.055) / 1.055) ** 2.4
                 for c in range(256)], dtype=np.float32)
_M = np.array([[0.4124564, 0.3575761, 0.1804375], [0.2126729, 0.7151522, 0.0721750],
               [0.0193339, 0.1191920, 0.9503041]], dtype=np.float32)
_WHITE = np.array([0.95047, 1.0, 1.08883], dtype=np.float32)


def srgb_to_lab(rgb: np.ndarray) -> np.ndarray:
    """uint8 [..., 3] -> float32 Lab [..., 3] (D65)."""
    xyz = _LIN[rgb] @ _M.T / _WHITE
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16.0 / 116.0)
    L = 116.0 * f[..., 1] - 16.0
    a = 500.0 * (f[..., 0] - f[..., 1])
    b = 200.0 * (f[..., 1] - f[..., 2])
    return np.stack([L, a, b], axis=-1).astype(np.float32)


def _kmeans3(lab: np.ndarray, iterations: int = 8):
    order = np.argsort(lab[:, 0], kind="stable")
    centres = lab[order[[int(len(order) * q) for q in (0.2, 0.5, 0.8)]]].copy()
    for _ in range(iterations):
        d = ((lab[:, None, :] - centres[None]) ** 2).sum(-1)
        assign = d.argmin(1)
        for k in range(3):
            members = lab[assign == k]
            if len(members):
                centres[k] = members.mean(0)
    d = ((lab[:, None, :] - centres[None]) ** 2).sum(-1)
    assign = d.argmin(1)
    weights = np.bincount(assign, minlength=3) / len(assign)
    order = np.argsort(-weights, kind="stable")
    return centres[order], weights[order]


def color_features(square: np.ndarray, size: int = 64) -> np.ndarray:
    """square: uint8 224 x 224 x 3 (the padded model input). Returns DIM floats."""
    from PIL import Image

    small = np.asarray(Image.fromarray(square).resize((size, size), Image.Resampling.BILINEAR), dtype=np.uint8)
    flat = small.reshape(-1, 3).astype(np.int16)
    mask = (flat.min(1) < 236) | ((flat.max(1) - flat.min(1)) > 14)
    low_mask = 0.0
    if mask.mean() < 0.03:
        low_mask = 1.0
        grid = np.zeros((size, size), dtype=bool)
        q = size // 4
        grid[q:-q, q:-q] = True
        mask = grid.reshape(-1)
    lab_img = srgb_to_lab(small)
    lab = lab_img.reshape(-1, 3)[mask]
    L, a, b = lab[:, 0], lab[:, 1], lab[:, 2]
    C = np.hypot(a, b)
    hue = np.arctan2(b, a)
    if C.mean() >= 5.0:  # below this the garment is effectively achromatic and hue is noise
        w = C / C.sum()
        hc, hs = float((w * np.cos(hue)).sum()), float((w * np.sin(hue)).sum())
        concentration = float(np.hypot(hc, hs))
    else:
        hc, hs, concentration = 0.0, 0.0, 0.0
    neutral = C < 12.0
    sample = lab[:: max(1, len(lab) // 512)]
    centres, weights = _kmeans3(sample)
    chroma_mask = ~neutral
    if chroma_mask.sum() > 0:
        bins = ((hue[chroma_mask] + np.pi) / (2 * np.pi) * 12).astype(int) % 12
        mass = np.bincount(bins, weights=C[chroma_mask], minlength=12)
        mass = mass / mass.sum()
        hue_bins = float((mass >= 0.05).sum())
        nz = mass[mass > 0]
        entropy = float(-(nz * np.log(nz)).sum())
    else:
        hue_bins, entropy = 0.0, 0.0
    Lgrid = lab_img[..., 0]
    gy, gx = np.abs(np.diff(Lgrid, axis=0))[:, :-1], np.abs(np.diff(Lgrid, axis=1))[:-1, :]
    grad = (gx + gy).reshape(-1)
    grad_mask = mask.reshape(size, size)[:-1, :-1].reshape(-1)
    texture = float(grad[grad_mask].mean() / 100.0) if grad_mask.any() else 0.0
    mean_lab = lab.mean(0)
    spread = float(np.linalg.norm(lab - mean_lab, axis=1).mean() / 100.0)
    off_dom = float((np.linalg.norm(lab - centres[0], axis=1) > 20.0).mean())
    out = [
        float(mask.mean()), low_mask,
        float(L.mean()), float(L.std()), float(a.mean()), float(b.mean()), float(C.mean()), float(C.std()),
        hc / (concentration + 1e-6) if concentration > 0 else 0.0, hs / (concentration + 1e-6) if concentration > 0 else 0.0,
        concentration,
        float(neutral.mean()), float((L < 25).mean()), float((L > 85).mean()),
        *centres[0].tolist(), float(weights[0]), *centres[1].tolist(), float(weights[1]),
        hue_bins, entropy, texture, spread, off_dom,
    ]
    return np.asarray(out, dtype=np.float32)


def dominant_delta_e(ci: np.ndarray, cj: np.ndarray) -> np.ndarray:
    """CIE76 distance between the first dominant colours of two items (vectorised)."""
    a = ci[..., [INDEX["dom1_L"], INDEX["dom1_a"], INDEX["dom1_b"]]]
    b = cj[..., [INDEX["dom1_L"], INDEX["dom1_a"], INDEX["dom1_b"]]]
    return np.linalg.norm(a - b, axis=-1)


def is_neutral(c: np.ndarray) -> np.ndarray:
    return c[..., INDEX["neutral_frac"]] >= 0.6
