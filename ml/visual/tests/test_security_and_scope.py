"""Guards for the rules in the task: no tokens, no data or weights in git,
and nothing outside ml/visual is touched by the legacy import."""

import json
import re
from pathlib import Path

VISUAL = Path(__file__).resolve().parents[1]
TOKEN = re.compile(r"hf_[A-Za-z0-9]{30,}")


def test_token_check_reports_booleans_only(monkeypatch):
    from visualml import hf_access

    monkeypatch.setenv("HF_TOKEN", "hf_" + "x" * 34)
    report = hf_access.token_present()
    text = json.dumps(report)
    assert "xxxx" not in text
    assert report["environment_variables_set"]["HF_TOKEN"] is True


def test_no_token_like_strings_in_tracked_sources():
    for path in VISUAL.rglob("*"):
        if path.is_file() and not any(part in ("data", "cache", "artifacts", "__pycache__", ".pytest_cache") for part in path.parts):
            if path.suffix in (".py", ".md", ".json", ".txt", ".toml", ".cfg", ".yml", ".yaml"):
                assert not TOKEN.search(path.read_text(encoding="utf-8", errors="ignore")), path


def test_gitignore_blocks_data_weights_and_secrets():
    rules = (VISUAL / ".gitignore").read_text(encoding="utf-8").split()
    for rule in ("data/", "cache/", "*.onnx", "*.pt", "*.npy", "*.parquet", "*.jpg", "*.png", ".env", "*.pkl"):
        assert rule in rules, rule


def test_legacy_import_redirects_data_into_visual(isolated_dirs):
    from visualml.legacy import load_legacy

    modules = load_legacy()
    assert str(modules["preprocessing"].RAW_DIR).startswith(str(isolated_dirs))
    assert str(modules["preprocessing"].PROCESSED_DIR).startswith(str(isolated_dirs))
    assert str(modules["download_data"].RAW_DIR).startswith(str(isolated_dirs))
