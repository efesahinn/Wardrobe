"""Paths, config loading, hashing and determinism helpers."""

from __future__ import annotations

import hashlib
import json
import os
import random
from pathlib import Path
from typing import Any

import numpy as np

VISUAL_ROOT = Path(__file__).resolve().parents[2]  # ml/visual
ML_ROOT = VISUAL_ROOT.parent  # ml
REPO_ROOT = ML_ROOT.parent
CONFIG_DIR = VISUAL_ROOT / "configs"
REPORTS_DIR = VISUAL_ROOT / "reports"
ARTIFACTS_DIR = VISUAL_ROOT / "artifacts"


def data_dir() -> Path:
    """Where third-party data lives. Never inside a tracked folder by default."""
    return Path(os.environ.get("VISUAL_DATA_DIR", VISUAL_ROOT / "data")).resolve()


def cache_dir() -> Path:
    return Path(os.environ.get("VISUAL_CACHE_DIR", VISUAL_ROOT / "cache")).resolve()


def load_json(path: Path) -> Any:
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def write_json(path: Path, payload: Any, indent: int | None = 2) -> None:
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump(payload, handle, indent=indent, ensure_ascii=False, default=_json_default)
        handle.write("\n")


def write_text(path: Path, text: str) -> None:
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text if text.endswith("\n") else text + "\n")


def _json_default(value: Any) -> Any:
    if isinstance(value, (np.integer,)):
        return int(value)
    if isinstance(value, (np.floating,)):
        return float(value)
    if isinstance(value, np.ndarray):
        return value.tolist()
    if isinstance(value, Path):
        return str(value)
    raise TypeError(f"not JSON serializable: {type(value)}")


def visual_config() -> dict:
    return load_json(CONFIG_DIR / "visual.json")


def encoder_registry() -> dict:
    return load_json(CONFIG_DIR / "encoders.json")


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path, chunk: int = 1 << 20) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        while True:
            block = handle.read(chunk)
            if not block:
                break
            digest.update(block)
    return digest.hexdigest()


def seed_everything(seed: int, threads: int | None = None) -> None:
    """Seeds Python, NumPy and (if installed) PyTorch; asks PyTorch for
    deterministic kernels. CPU training is then repeatable run to run."""
    random.seed(seed)
    np.random.seed(seed)
    try:
        import torch

        torch.manual_seed(seed)
        torch.use_deterministic_algorithms(True, warn_only=True)
        if threads:
            torch.set_num_threads(threads)
    except ImportError:  # torch is optional for audit-only use
        pass


def relpath(path: Path) -> str:
    """Repository-relative path for reports (never an absolute local path)."""
    try:
        return str(Path(path).resolve().relative_to(REPO_ROOT)).replace("\\", "/")
    except ValueError:
        return Path(path).name
