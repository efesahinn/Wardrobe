"""Shared fixtures. Everything built here is SYNTHETIC test data."""

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
sys.path.insert(0, str(Path(__file__).resolve().parent))


@pytest.fixture()
def isolated_dirs(tmp_path, monkeypatch):
    monkeypatch.setenv("VISUAL_DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("VISUAL_CACHE_DIR", str(tmp_path / "cache"))
    return tmp_path


@pytest.fixture()
def synthetic_polyvore(isolated_dirs):
    from synthetic_polyvore import build

    return build(isolated_dirs / "data" / "polyvore")
