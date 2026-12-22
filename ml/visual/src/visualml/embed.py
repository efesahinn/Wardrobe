"""Embedding extraction and the on-disk embedding cache.

A cache folder holds vectors.npy (float32, L2-normalized), ids.json (row order)
and manifest.json (encoder id, preprocessing id, dimension, counts, failures).
Cache folders live under cache/ and are never committed. A cache is reused
only when its manifest matches the requested encoder and preprocessing.
"""

from __future__ import annotations

import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable

import numpy as np

from .common import load_json, write_json
from .images import CROP_PREPROCESS_ID, PREPROCESS_ID, ImageDecodeError, load_image, to_square_uint8


def preprocess_id(mode: str) -> str:
    return PREPROCESS_ID if mode == "pad" else CROP_PREPROCESS_ID


def save_cache(folder: Path, ids: list[str], vectors: np.ndarray, manifest: dict) -> None:
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    np.save(folder / "vectors.npy", vectors.astype(np.float32))
    write_json(folder / "ids.json", ids, indent=None)
    manifest = dict(manifest, count=len(ids), dim=int(vectors.shape[1]) if len(ids) else 0,
                    created_utc=datetime.now(timezone.utc).isoformat(timespec="seconds"))
    write_json(folder / "manifest.json", manifest)


def load_cache(folder: Path, expect: dict | None = None):
    folder = Path(folder)
    if not (folder / "manifest.json").exists():
        return None
    manifest = load_json(folder / "manifest.json")
    for key, value in (expect or {}).items():
        if manifest.get(key) != value:
            return None
    ids = load_json(folder / "ids.json")
    vectors = np.load(folder / "vectors.npy")
    return vectors, {item_id: i for i, item_id in enumerate(ids)}, manifest


def embed_image_stream(encoder, stream: Iterable[tuple[str, bytes]], mode: str = "pad", batch_size: int = 64,
                       log=print, log_every: int = 2000):
    """stream yields (item_id, image bytes). Returns ids, vectors, failures."""
    ids, vectors, failures = [], [], {}
    pending_ids, pending = [], []
    started = time.perf_counter()

    def flush():
        if pending:
            vectors.append(encoder.encode_uint8(np.stack(pending), batch_size))
            ids.extend(pending_ids)
            pending.clear()
            pending_ids.clear()

    seen = 0
    for item_id, data in stream:
        seen += 1
        if not data:
            failures[item_id] = "empty image bytes"
            continue
        try:
            pending.append(to_square_uint8(load_image(data), mode))
            pending_ids.append(item_id)
        except ImageDecodeError as error:
            failures[item_id] = f"decode error: {error}"[:200]
        if len(pending) >= batch_size:
            flush()
        if seen % log_every == 0:
            log(f"  embedded {seen} images ({time.perf_counter() - started:.0f}s)")
    flush()
    matrix = np.concatenate(vectors) if vectors else np.zeros((0, encoder.embed_dim), dtype=np.float32)
    return ids, matrix, failures


def embed_texts(encoder, ids: list[str], texts: list[str], batch_size: int = 128):
    return ids, encoder.encode_text(texts, batch_size)
