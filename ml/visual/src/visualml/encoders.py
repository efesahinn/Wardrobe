"""Frozen encoders behind one interface.

Every encoder returns L2-normalized float32 embeddings. Checkpoints are
downloaded into cache/weights, verified against the SHA-256 in
configs/encoders.json, and loaded with torch.load(weights_only=True), so a
checkpoint can never execute code. Nothing here is fine-tuned.
"""

from __future__ import annotations

import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

import numpy as np

from .common import cache_dir, encoder_registry, sha256_file
from .images import normalize


@dataclass
class Encoder:
    encoder_id: str
    spec: dict
    embed_dim: int
    mean: tuple
    std: tuple
    _image_fn: Callable[[np.ndarray], np.ndarray]
    _text_fn: Callable[[list[str]], np.ndarray] | None = None
    torch_module: object | None = None  # the image tower, for ONNX export

    def encode_uint8(self, pixels: np.ndarray, batch_size: int = 64) -> np.ndarray:
        """pixels: N x 224 x 224 x 3 uint8 (already squared and resized)."""
        out = []
        for start in range(0, len(pixels), batch_size):
            out.append(self._image_fn(np.asarray(pixels[start : start + batch_size])))
        if not out:
            return np.zeros((0, self.embed_dim), dtype=np.float32)
        return _l2(np.concatenate(out).astype(np.float32))

    def encode_text(self, texts: list[str], batch_size: int = 128) -> np.ndarray:
        if self._text_fn is None:
            raise NotImplementedError(f"{self.encoder_id} has no text tower")
        out = [self._text_fn(texts[i : i + batch_size]) for i in range(0, len(texts), batch_size)]
        return _l2(np.concatenate(out).astype(np.float32))


def _l2(x: np.ndarray) -> np.ndarray:
    norms = np.linalg.norm(x, axis=1, keepdims=True)
    return x / np.clip(norms, 1e-12, None)


def weights_path(spec: dict) -> Path:
    return cache_dir() / "weights" / spec["url"].rsplit("/", 1)[-1]


def fetch_weights(spec: dict) -> Path:
    """Downloads a pinned checkpoint once and verifies its SHA-256."""
    path = weights_path(spec)
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(path.suffix + ".part")
        request = urllib.request.Request(spec["url"], headers={"User-Agent": "wardrobe-visual-ml"})
        with urllib.request.urlopen(request, timeout=120) as response, open(tmp, "wb") as handle:
            while True:
                block = response.read(1 << 20)
                if not block:
                    break
                handle.write(block)
        tmp.rename(path)
    actual = sha256_file(path)
    if spec.get("sha256") and actual != spec["sha256"]:
        raise SystemExit(f"SHA-256 mismatch for {path.name}: expected {spec['sha256']}, got {actual}")
    return path


def load_encoder(encoder_id: str, threads: int | None = None) -> Encoder:
    spec = encoder_registry()[encoder_id]
    kind = spec["kind"]
    if kind == "colorhist":
        return _colorhist(encoder_id, spec)
    import torch

    if threads:
        torch.set_num_threads(threads)
    if kind == "tinyclip":
        return _tinyclip(encoder_id, spec)
    if kind == "timm":
        return _timm(encoder_id, spec)
    if kind == "hf_transformers_clip":
        return _hf_clip(encoder_id, spec)
    raise ValueError(f"unknown encoder kind {kind}")


def _torch_image_fn(module, mean, std):
    import torch

    def run(pixels: np.ndarray) -> np.ndarray:
        x = torch.from_numpy(normalize(pixels, mean, std))
        with torch.inference_mode():
            return module(x).float().numpy()

    return run


def _tinyclip(encoder_id: str, spec: dict) -> Encoder:
    import open_clip
    import torch
    from open_clip.model import CLIP

    vision, text = spec["vision"], spec["text"]
    model = CLIP(
        embed_dim=spec["embed_dim"],
        vision_cfg=dict(image_size=vision["image_size"], layers=vision["layers"], width=vision["width"], patch_size=vision["patch_size"]),
        text_cfg=dict(context_length=text["context_length"], vocab_size=text["vocab_size"], width=text["width"], heads=text["heads"], layers=text["layers"]),
        quick_gelu=spec.get("quick_gelu", False),
    )
    checkpoint = torch.load(fetch_weights(spec), map_location="cpu", weights_only=True)
    state = checkpoint.get("state_dict", checkpoint)
    renamed = {}
    for key, value in state.items():
        for prefix in ("module.", "_image_encoder.", "_text_encoder.", "_logit_scale."):
            key = key.replace(prefix, "")
        renamed[key] = value.float()
    missing, unexpected = model.load_state_dict(renamed, strict=False)
    if missing or unexpected:
        raise SystemExit(f"{encoder_id}: checkpoint mismatch, missing={missing[:5]} unexpected={unexpected[:5]}")
    model.eval()
    tokenizer = open_clip.get_tokenizer(spec["tokenizer"])

    def text_fn(texts: list[str]) -> np.ndarray:
        with torch.inference_mode():
            return model.encode_text(tokenizer(texts)).float().numpy()

    return Encoder(
        encoder_id, spec, spec["embed_dim"], tuple(spec["mean"]), tuple(spec["std"]),
        _torch_image_fn(model.encode_image, spec["mean"], spec["std"]), text_fn, model.visual,
    )


def _timm(encoder_id: str, spec: dict) -> Encoder:
    import timm
    import torch

    model = timm.create_model(spec["model"], pretrained=False, num_classes=1000)
    model.load_state_dict(torch.load(fetch_weights(spec), map_location="cpu", weights_only=True))
    model.reset_classifier(0)
    model.eval()
    return Encoder(encoder_id, spec, spec["embed_dim"], tuple(spec["mean"]), tuple(spec["std"]),
                   _torch_image_fn(model, spec["mean"], spec["std"]), None, model)


def _hf_clip(encoder_id: str, spec: dict) -> Encoder:  # pragma: no cover - needs Hugging Face access
    import torch
    from transformers import CLIPModel, CLIPTokenizer

    model = CLIPModel.from_pretrained(spec["repo_id"], revision=spec.get("revision"), use_safetensors=True).eval()
    tokenizer = CLIPTokenizer.from_pretrained(spec["repo_id"], revision=spec.get("revision"))

    class ImageTower(torch.nn.Module):
        def __init__(self, clip):
            super().__init__()
            self.clip = clip

        def forward(self, pixel_values):
            return self.clip.get_image_features(pixel_values=pixel_values)

    tower = ImageTower(model).eval()

    def text_fn(texts):
        batch = tokenizer(texts, padding=True, truncation=True, max_length=77, return_tensors="pt")
        with torch.inference_mode():
            return model.get_text_features(**batch).float().numpy()

    return Encoder(encoder_id, spec, spec["embed_dim"], tuple(spec["mean"]), tuple(spec["std"]),
                   _torch_image_fn(tower, spec["mean"], spec["std"]), text_fn, tower)


def colorhist_features(pixels: np.ndarray, bins: int = 4) -> np.ndarray:
    """RGB histogram of the central 64% of each image. Colour only, no shape."""
    n, h, w, _ = pixels.shape
    top, left = int(h * 0.18), int(w * 0.18)
    centre = pixels[:, top : h - top, left : w - left].reshape(n, -1, 3).astype(np.int32) * bins // 256
    codes = centre[..., 0] * bins * bins + centre[..., 1] * bins + centre[..., 2]
    hist = np.stack([np.bincount(row, minlength=bins**3) for row in codes]).astype(np.float32)
    return np.sqrt(hist / hist.sum(axis=1, keepdims=True))


def _colorhist(encoder_id: str, spec: dict) -> Encoder:
    bins = spec["bins"]
    return Encoder(encoder_id, spec, bins**3, (0.0, 0.0, 0.0), (1.0, 1.0, 1.0),
                   lambda pixels: colorhist_features(pixels, bins))
