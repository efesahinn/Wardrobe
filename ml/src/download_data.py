"""Download the pinned FashionStylist annotation files and verify SHA-256.

Files go to ml/data/raw/<dataset>/ which is git-ignored: the dataset is
never committed or redistributed from this repository.

Usage (from ml/):  python -m src.download_data
"""

from __future__ import annotations

import argparse
import hashlib
import sys
import urllib.request
from datetime import datetime, timezone

from .common import RAW_DIR, datasets_config, write_json


def sha256_of(path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(dataset_key: str, force: bool = False) -> dict:
    source = datasets_config()[dataset_key]
    target_root = RAW_DIR / dataset_key
    target_root.mkdir(parents=True, exist_ok=True)
    log = {
        "dataset": dataset_key,
        "license": source["license"],
        "pinned_commit": source["pinned_commit"],
        "retrieved_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "files": {},
    }
    for relative, expected in source["files"].items():
        target = target_root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        url = f"{source['base_url']}/{relative}"
        if force or not target.exists() or sha256_of(target) != expected:
            print(f"downloading {url}")
            request = urllib.request.Request(url, headers={"User-Agent": "wardrobe-ml-pipeline"})
            with urllib.request.urlopen(request, timeout=60) as response:
                payload = response.read()
            target.write_bytes(payload)
        actual = sha256_of(target)
        if actual != expected:
            raise SystemExit(
                f"SHA-256 mismatch for {relative}: expected {expected}, got {actual}. "
                "The upstream file changed; review it before updating configs/datasets.json."
            )
        log["files"][relative] = {"url": url, "sha256": actual, "bytes": target.stat().st_size}
    write_json(target_root / "download_log.json", log)
    return log


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dataset", default="fashionstylist_v1_en")
    parser.add_argument("--force", action="store_true")
    args = parser.parse_args(argv)
    log = download(args.dataset, args.force)
    print(f"verified {len(log['files'])} files for {args.dataset}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
