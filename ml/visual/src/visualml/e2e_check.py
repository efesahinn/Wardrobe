"""End-to-end check of the app pipeline with ONNX Runtime only:
photo bytes -> preprocessing (images.py) -> int8 image encoder -> pairwise head.

Runs where the images are (numpy, pillow, pyarrow, onnxruntime; no PyTorch).

    python -m visualml.e2e_check embed --spec SPEC --encoder ENC.onnx --work DIR [--max-seconds 150]
    python -m visualml.e2e_check score --spec SPEC --head HEAD.onnx --work DIR

The spec lists the items (all from the Polyvore test parquet) and the outfit
tuples to score. Results are written to DIR/e2e_scores.json and compared,
elsewhere, with the scores of the PyTorch head on the cached fp32 embeddings.
"""

from __future__ import annotations

import argparse
import json
import time
from pathlib import Path

import numpy as np

from .extract_features import iter_parquet
from .images import ImageDecodeError, load_image, normalize, to_square_uint8

MEAN = (0.48145466, 0.4578275, 0.40821073)
STD = (0.26862954, 0.26130258, 0.27577711)
SLOTS = {"tops": 1, "bottoms": 2, "dresses": 3, "outerwear": 4, "shoes": 5}


def _session(path, threads):
    import onnxruntime as ort

    options = ort.SessionOptions()
    options.intra_op_num_threads = threads
    return ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])


def embed(spec: dict, encoder: Path, work: Path, data: Path, max_seconds: float, threads: int) -> bool:
    work.mkdir(parents=True, exist_ok=True)
    done = set()
    for p in work.glob("emb_*.npz"):
        done.update(np.load(p)["ids"].tolist())
    todo = set(spec["items"]) - done
    if not todo:
        return True
    sess = _session(encoder, threads)
    deadline = time.time() + max_seconds
    ids, squares = [], []
    index = len(list(work.glob("emb_*.npz")))
    started = time.time()

    def flush():
        nonlocal index
        if not ids:
            return
        x = normalize(np.stack(squares), MEAN, STD)
        t0 = time.perf_counter()
        v = np.concatenate([sess.run(None, {"image": x[s : s + 32]})[0] for s in range(0, len(x), 32)])
        np.savez(work / f"emb_{index:04d}.npz", ids=np.array(ids), vectors=v.astype(np.float32),
                 encode_ms_per_image=np.array((time.perf_counter() - t0) * 1000 / len(ids)))
        index += 1
        ids.clear()
        squares.clear()

    for item_id, data_bytes in iter_parquet(data / "data" / "disjoint" / "test.parquet", todo):
        try:
            squares.append(to_square_uint8(load_image(data_bytes), "pad"))
            ids.append(item_id)
        except ImageDecodeError:
            continue
        if len(ids) >= 500:
            flush()
            print(f"embedded {index * 500} ({time.time() - started:.0f}s)", flush=True)
            if time.time() > deadline:
                return False
    flush()
    return True


def score(spec: dict, head: Path, work: Path, threads: int) -> None:
    vectors, per_image_ms = {}, []
    for p in sorted(work.glob("emb_*.npz")):
        z = np.load(p)
        per_image_ms.append(float(z["encode_ms_per_image"]))
        for i, v in zip(z["ids"].tolist(), z["vectors"]):
            vectors[i] = v
    sess = _session(head, threads)
    tuples = spec["tuples"]
    items = np.zeros((len(tuples), 4, 512), np.float32)
    slots = np.zeros((len(tuples), 4), np.int64)
    for b, t in enumerate(tuples):
        for k, i in enumerate(t):
            items[b, k] = vectors[i]
            slots[b, k] = SLOTS[spec["slot"][i]]
    mask = slots > 0
    t0 = time.perf_counter()
    logits = np.concatenate([sess.run(None, {"items": items[s : s + 4096], "slots": slots[s : s + 4096], "mask": mask[s : s + 4096]})[0]
                             for s in range(0, len(tuples), 4096)])
    head_ms = (time.perf_counter() - t0) * 1000
    out = {"logits": [round(float(x), 6) for x in logits], "items_embedded": len(vectors),
           "encoder_ms_per_image_batch32": float(np.mean(per_image_ms)), "head_ms_total": head_ms, "tuples": len(tuples)}
    (work / "e2e_scores.json").write_text(json.dumps(out))
    print({k: v for k, v in out.items() if k != "logits"})


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["embed", "score"])
    parser.add_argument("--spec", required=True)
    parser.add_argument("--encoder")
    parser.add_argument("--head")
    parser.add_argument("--work", required=True)
    parser.add_argument("--data", default="data/polyvore")
    parser.add_argument("--max-seconds", type=float, default=150)
    parser.add_argument("--threads", type=int, default=4)
    args = parser.parse_args(argv)
    spec = json.loads(Path(args.spec).read_text(encoding="utf-8"))
    if args.command == "embed":
        complete = embed(spec, Path(args.encoder), Path(args.work), Path(args.data), args.max_seconds, args.threads)
        print("complete" if complete else "stopped at the time budget; run again to resume")
        return 0 if complete else 3
    score(spec, Path(args.head), Path(args.work), args.threads)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
