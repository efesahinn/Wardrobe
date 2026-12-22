"""One pass over the Polyvore item images: everything later steps need.

Runs where the images are, with numpy + pillow + pyarrow + onnxruntime only
(no PyTorch), so it works on a small CPU machine. For every item used by an
app-shape outfit of the chosen variant it writes:

* image SHA-256 (exact duplicates) and 64-bit difference hash (near-duplicate
  candidates), and a 16 x 16 RGB thumbnail of the padded square used to
  verify whether a hash match is a real near-duplicate or a collision;
* the frozen encoder embedding (ONNX, L2-normalized);
* the explicit colour vector (`color.py`).

Work is written in resumable shards under cache/features/<run>/shards and
merged at the end. Nothing here is committed.

    python -m visualml.extract_features --onnx cache/onnx/encoder_tinyclip-vit40m32-laion400m.onnx
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import time
from pathlib import Path

import numpy as np

from .color import DIM as COLOR_DIM
from .color import color_features
from .images import PREPROCESS_ID, ImageDecodeError, load_image, normalize, to_square_uint8

MEAN = (0.48145466, 0.4578275, 0.40821073)
STD = (0.26862954, 0.26130258, 0.27577711)
PARQUET = {"train": "train", "valid": "validation", "test": "test"}


def dhash64(image) -> int:
    from PIL import Image

    small = np.asarray(image.convert("L").resize((9, 8), Image.Resampling.BILINEAR), dtype=np.int16)
    bits = (small[:, 1:] > small[:, :-1]).flatten()
    return int("".join("1" if b else "0" for b in bits), 2)


def wanted_items(data: Path, variant: str, cache: Path | None = None) -> dict[str, list[str]]:
    if cache is not None and cache.exists():
        with open(cache, encoding="utf-8") as handle:
            return json.load(handle)
    from .polyvore import PolyvoreDataset
    from .polyvore_tasks import project_app_shape

    ds = PolyvoreDataset.open(data, variant)
    out = {}
    for split in ("train", "valid", "test"):
        items = set()
        for outfit in ds.outfits(split):
            projected, _, _ = project_app_shape(ds, outfit.item_ids)
            if projected:
                items.update(projected)
        out[split] = sorted(items)
    if cache is not None:
        with open(cache, "w", encoding="utf-8") as handle:
            json.dump(out, handle)
    return out


def iter_parquet(path: Path, wanted: set[str], batch_rows: int = 256):
    import pyarrow.parquet as pq

    handle = pq.ParquetFile(path, buffer_size=8 << 20, pre_buffer=False)
    for batch in handle.iter_batches(batch_size=batch_rows, columns=["item_id", "image"]):
        ids = batch.column(0).to_pylist()
        images = batch.column(1)
        for k, item_id in enumerate(ids):
            if item_id in wanted:
                value = images[k].as_py()
                yield item_id, (value or {}).get("bytes") or b""


def run_split(split: str, data: Path, variant: str, wanted: list[str], session, out_dir: Path, shard_size: int, log,
              deadline: float | None = None) -> bool:
    """Returns True when the split is complete, False when it stopped at the deadline."""
    shard_dir = out_dir / "shards"
    shard_dir.mkdir(parents=True, exist_ok=True)
    done = set()
    for path in sorted(shard_dir.glob(f"{split}_*.npz")):
        done.update(np.load(path, allow_pickle=False)["ids"].tolist())
    todo = set(wanted) - done
    log(f"{split}: {len(wanted)} items, {len(done)} already done, {len(todo)} to do")
    if not todo:
        return True
    index = len(list(shard_dir.glob(f"{split}_*.npz")))
    buf = {"ids": [], "sha": [], "dhash": [], "thumb": [], "color": [], "square": [], "fail": []}
    started = time.time()
    processed = 0

    def flush(final=False):
        nonlocal index
        if not buf["ids"] and not buf["fail"]:
            return
        squares = np.stack(buf["square"]) if buf["square"] else np.zeros((0, 224, 224, 3), np.uint8)
        vectors = []
        for s in range(0, len(squares), 32):
            vectors.append(session.run(None, {"image": normalize(squares[s : s + 32], MEAN, STD)})[0])
        vectors = np.concatenate(vectors) if vectors else np.zeros((0, 512), np.float32)
        np.savez(shard_dir / f"{split}_{index:04d}.npz", ids=np.array(buf["ids"]), sha=np.array(buf["sha"]),
                 dhash=np.array(buf["dhash"], dtype=np.uint64), thumb=np.stack(buf["thumb"]) if buf["thumb"] else np.zeros((0, 16, 16, 3), np.uint8),
                 color=np.stack(buf["color"]) if buf["color"] else np.zeros((0, COLOR_DIM), np.float32),
                 vectors=vectors.astype(np.float32), failed=np.array(buf["fail"] or [""])[: len(buf["fail"])])
        index += 1
        for key in buf:
            buf[key].clear()

    from PIL import Image

    for item_id, data_bytes in iter_parquet(data / "data" / variant / f"{PARQUET[split]}.parquet", todo):
        processed += 1
        try:
            image = load_image(data_bytes)
        except ImageDecodeError:
            buf["fail"].append(item_id)
            continue
        square = to_square_uint8(image, "pad")
        buf["ids"].append(item_id)
        buf["sha"].append(hashlib.sha256(data_bytes).hexdigest())
        buf["dhash"].append(dhash64(image))
        buf["thumb"].append(np.asarray(Image.fromarray(square).resize((16, 16), Image.Resampling.BILINEAR), dtype=np.uint8))
        buf["color"].append(color_features(square))
        buf["square"].append(square)
        if len(buf["ids"]) >= shard_size:
            flush()
            rate = processed / (time.time() - started)
            log(f"{split}: {processed}/{len(todo)} ({rate:.1f} img/s)")
            if deadline is not None and time.time() > deadline:
                log(f"{split}: stopping at the time budget; re-run to resume")
                return False
    flush(final=True)
    return True


def merge(out_dir: Path, splits, manifest: dict) -> None:
    parts = {k: [] for k in ("ids", "sha", "dhash", "thumb", "color", "vectors")}
    split_of, failed = [], []
    for split in splits:
        for path in sorted((out_dir / "shards").glob(f"{split}_*.npz")):
            z = np.load(path, allow_pickle=False)
            for key in parts:
                parts[key].append(z[key])
            split_of += [split] * len(z["ids"])
            failed += [(split, f) for f in z["failed"].tolist() if f]
    merged = {k: np.concatenate(v) for k, v in parts.items()}
    np.save(out_dir / "vectors.npy", merged["vectors"])
    np.save(out_dir / "color.npy", merged["color"])
    np.save(out_dir / "thumbs.npy", merged["thumb"])
    np.save(out_dir / "dhash.npy", merged["dhash"])
    with open(out_dir / "items.json", "w", encoding="utf-8") as handle:
        json.dump({"ids": merged["ids"].tolist(), "split": split_of, "sha256": merged["sha"].tolist(), "failed": failed}, handle)
    manifest.update(count=int(len(merged["ids"])), failed=len(failed))
    with open(out_dir / "manifest.json", "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, indent=2)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Hashes, thumbnails, embeddings and colour features for Polyvore items")
    parser.add_argument("--data", default="data/polyvore")
    parser.add_argument("--variant", default="disjoint")
    parser.add_argument("--onnx", required=True)
    parser.add_argument("--encoder-id", default="tinyclip-vit40m32-laion400m")
    parser.add_argument("--out", default=None)
    parser.add_argument("--threads", type=int, default=os.cpu_count() or 2)
    parser.add_argument("--shard-size", type=int, default=2000)
    parser.add_argument("--splits", default="train,valid,test")
    parser.add_argument("--max-seconds", type=float, default=None, help="stop cleanly after this long (resumable)")
    parser.add_argument("--merge-only", action="store_true")
    args = parser.parse_args(argv)
    import onnxruntime as ort

    data = Path(args.data)
    out_dir = Path(args.out or f"cache/features/polyvore_{args.variant}__{args.encoder_id}__{PREPROCESS_ID}")
    out_dir.mkdir(parents=True, exist_ok=True)
    log_path = out_dir / "extract.log"

    def log(message):
        line = f"{time.strftime('%H:%M:%S')} {message}"
        print(line, flush=True)
        with open(log_path, "a", encoding="utf-8") as handle:
            handle.write(line + "\n")

    deadline = time.time() + args.max_seconds if args.max_seconds else None
    wanted = wanted_items(data, args.variant, out_dir / "wanted.json")
    splits = args.splits.split(",")
    if not args.merge_only:
        options = ort.SessionOptions()
        options.intra_op_num_threads = args.threads
        session = ort.InferenceSession(args.onnx, options, providers=["CPUExecutionProvider"])
        log({s: len(v) for s, v in wanted.items()})
        for split in splits:
            if not run_split(split, data, args.variant, wanted[split], session, out_dir, args.shard_size, log, deadline):
                return 3
        return 0
    onnx_sha = hashlib.sha256(Path(args.onnx).read_bytes()).hexdigest() if Path(args.onnx).is_file() else None
    merge(out_dir, splits, {"encoder_id": args.encoder_id, "onnx_sha256": onnx_sha, "preprocess_id": PREPROCESS_ID,
                            "variant": args.variant, "color_features": "color.py FEATURE_NAMES", "items_wanted": {s: len(v) for s, v in wanted.items()}})
    log("done")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
