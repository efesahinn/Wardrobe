"""Smart Generate v3 ONNX export, parity checks, benchmarks and model manifest.

    python -m visualml.export_v3            # uses cache/v3/chosen_head.pt; never retrains

Writes to artifacts/onnx/v3/ (git-ignored):
  head_pairwise_v3.onnx            compatibility head, opset 17, dynamic batch and item count
  encoder_...int8.onnx / .onnx     copied image encoders (int8 is the one to bundle)
  *.ort + required_operators.config  ORT-format models for ONNX Runtime Mobile
and to reports/results/ (committed):
  visual_model_manifest_v3.json    versioned manifest: files, hashes, I/O, preprocessing, calibration
  export_v3.json                   parity, operator sets, sizes, latency

Parity uses the real held-out examples of the clean test split (cached
embeddings of real Polyvore images): every test example and FITB candidate
is scored by PyTorch and by ONNX Runtime and the metrics are recomputed.
"""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import time
from datetime import date
from pathlib import Path

import numpy as np
import torch
from torch import nn

from .common import ARTIFACTS_DIR, REPORTS_DIR, load_json, sha256_file, write_json
from .images import PREPROCESS_ID
from .metrics import auc
from .models_v3 import CompatV3
from .polyvore_v3 import WORK, Context
from .sets import fitb_as_examples
from .train_v3 import SLOTS, summary_metrics

OUT = ARTIFACTS_DIR / "onnx" / "v3"
ENCODER_ID = "tinyclip-vit40m32-laion400m"
OPSET = 17
MODEL_VERSION = "3.0.0-research"


class HeadForExport(nn.Module):
    """Plain-tensor interface for the image-only pairwise head."""

    def __init__(self, model: CompatV3):
        super().__init__()
        self.model = model

    def forward(self, items: torch.Tensor, slots: torch.Tensor, mask: torch.Tensor) -> torch.Tensor:
        zeros = torch.zeros(items.shape[0], items.shape[1], dtype=torch.long)
        return self.model({"emb": items, "slot": slots, "mask": mask, "fine": zeros, "cword": zeros,
                           "colz": items.new_zeros(1), "colraw": items.new_zeros(1)})


def load_chosen() -> tuple[CompatV3, dict]:
    cfg = load_json(WORK / "chosen_head_config.json")
    if cfg["use_color"] or cfg["use_meta"]:
        raise SystemExit("export_v3 expects the image-only head selected on 2026-12-22")
    model = CompatV3(cfg["head"], cfg["emb_dim"], cfg["n_slots"], cfg["n_fine"], cfg["n_cword"], cfg["use_emb"], False, False,
                     cfg["color_dim"], cfg["d"], cfg["dropout"])
    model.load_state_dict(torch.load(WORK / "chosen_head.pt", map_location="cpu", weights_only=True))
    return model.eval(), cfg


def export_head(model: CompatV3, path: Path) -> None:
    wrapped = HeadForExport(model).eval()
    x = torch.randn(3, 4, model.config["emb_dim"])
    s = torch.tensor([[1, 2, 5, 4], [3, 5, 0, 0], [1, 2, 5, 0]])
    m = s > 0
    torch.onnx.export(wrapped, (x, s, m), str(path), input_names=["items", "slots", "mask"], output_names=["logit"],
                      dynamic_axes={"items": {0: "batch", 1: "n_items"}, "slots": {0: "batch", 1: "n_items"},
                                    "mask": {0: "batch", 1: "n_items"}, "logit": {0: "batch"}},
                      opset_version=OPSET, dynamo=False)


def ops_of(path: Path) -> dict:
    import onnx

    m = onnx.load(str(path))
    return {"opset": [{"domain": o.domain or "ai.onnx", "version": o.version} for o in m.opset_import],
            "operators": sorted({f"{(n.domain or 'ai.onnx')}:{n.op_type}" for n in m.graph.node}),
            "inputs": [{"name": i.name, "type": onnx.helper.tensor_dtype_to_np_dtype(i.type.tensor_type.elem_type).name,
                        "shape": [d.dim_param or d.dim_value for d in i.type.tensor_type.shape.dim]} for i in m.graph.input],
            "outputs": [{"name": o.name, "shape": [d.dim_param or d.dim_value for d in o.type.tensor_type.shape.dim]} for o in m.graph.output]}


def session(path: Path, threads: int = 1):
    import onnxruntime as ort

    options = ort.SessionOptions()
    options.intra_op_num_threads = threads
    return ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])


def arrays(ctx: Context, tuples, width: int = 4):
    idx = np.full((len(tuples), width), -1)
    for b, t in enumerate(tuples):
        idx[b, : len(t)] = [ctx.store.row[i] for i in t]
    mask = idx >= 0
    safe = np.where(mask, idx, 0)
    items = (ctx.store.emb[safe] * mask[..., None]).astype(np.float32)
    slots = np.where(mask, ctx.store.slot[safe], 0).astype(np.int64)
    return items, slots, mask


def score_both(model, sess, ctx, tuples, chunk: int = 4096):
    pt, ox = [], []
    for s in range(0, len(tuples), chunk):
        items, slots, mask = arrays(ctx, tuples[s : s + chunk])
        with torch.inference_mode():
            pt.append(HeadForExport(model)(torch.from_numpy(items), torch.from_numpy(slots), torch.from_numpy(mask)).numpy())
        ox.append(sess.run(None, {"items": items, "slots": slots, "mask": mask})[0])
    return np.concatenate(pt), np.concatenate(ox)


def parity(model, head_path: Path, ctx: Context) -> dict:
    sess = session(head_path, threads=2)
    examples, fitb = ctx.evalsets["test"]
    ex_pt, ex_ox = score_both(model, sess, ctx, [e.items for e in examples])
    out = {"examples": len(examples), "max_abs_logit_diff_examples": float(np.abs(ex_pt - ex_ox).max()),
           "mean_abs_logit_diff_examples": float(np.abs(ex_pt - ex_ox).mean())}
    fitb_pt, fitb_ox, agree, n = {}, {}, 0, 0
    for name, qs in fitb.items():
        flat = [e.items for e in fitb_as_examples(qs)]
        a, b = score_both(model, sess, ctx, flat)
        pa, pb, p = [], [], 0
        for q in qs:
            k = len(q.candidates)
            pa.append(a[p : p + k])
            pb.append(b[p : p + k])
            agree += int(np.argmax(a[p : p + k]) == np.argmax(b[p : p + k]))
            n += 1
            p += k
        fitb_pt[name], fitb_ox[name] = pa, pb
        out[f"max_abs_logit_diff_fitb_{name}"] = float(np.abs(a - b).max())
    out["fitb_questions"] = n
    out["fitb_top_choice_agreement"] = agree / n
    women = ctx.segment_ids("test", "womenswear")
    m_pt = summary_metrics(examples, ex_pt, fitb, fitb_pt, women)
    m_ox = summary_metrics(examples, ex_ox, fitb, fitb_ox, women)
    keys = ("auc_all", "auc_same_fine", "auc_color_changed", "auc_type_swap", "fitb_slot", "fitb_fine", "fitb_color")
    out["womenswear_metrics_pytorch"] = {k: round(m_pt[k], 6) for k in keys}
    out["womenswear_metrics_onnx"] = {k: round(m_ox[k], 6) for k in keys}
    out["metric_max_abs_diff"] = max(abs(m_pt[k] - m_ox[k]) for k in keys)
    # variable item counts: 2, 3, 4 and padded to 5
    rng = np.random.default_rng(0)
    worst = 0.0
    for n_items in (2, 3, 4):
        tuples = [t for t in (e.items for e in examples) if len(t) == n_items][:500]
        if not tuples:
            continue
        a, b = score_both(model, sess, ctx, tuples)
        worst = max(worst, float(np.abs(a - b).max()))
        items, slots, mask = arrays(ctx, tuples, width=5)
        padded = sess.run(None, {"items": items, "slots": slots, "mask": mask})[0]
        worst = max(worst, float(np.abs(padded - b).max()))
    out["max_abs_logit_diff_by_item_count_and_padding"] = worst
    out["order_invariance_max_abs_diff"] = order_check(sess, ctx, [e.items for e in examples[:2000]], rng)
    return out


def order_check(sess, ctx, tuples, rng) -> float:
    items, slots, mask = arrays(ctx, tuples)
    base = sess.run(None, {"items": items, "slots": slots, "mask": mask})[0]
    worst = 0.0
    for b, t in enumerate(tuples):
        perm = rng.permutation(len(t))
        items[b, : len(t)] = items[b, perm]
        slots[b, : len(t)] = slots[b, perm]
    shuffled = sess.run(None, {"items": items, "slots": slots, "mask": mask})[0]
    worst = float(np.abs(shuffled - base).max())
    return worst


def bench(sess_fn, sizes, repeats=20) -> dict:
    out = {}
    for n in sizes:
        sess_fn(n)
        t = []
        for _ in range(repeats):
            s = time.perf_counter()
            sess_fn(n)
            t.append((time.perf_counter() - s) * 1000)
        out[str(n)] = {"median_ms": round(float(np.median(t)), 3), "p90_ms": round(float(np.quantile(t, 0.9)), 3)}
    return out


def to_ort(paths: list[Path]) -> dict:
    """Converts to ORT format for ONNX Runtime Mobile and records the operator config."""
    src = OUT / "mobile_src"
    shutil.rmtree(src, ignore_errors=True)
    src.mkdir(parents=True)
    for p in paths:
        shutil.copy2(p, src / p.name)
    cmd = [sys.executable, "-m", "onnxruntime.tools.convert_onnx_models_to_ort", "--output_dir", str(OUT / "ort"),
           "--optimization_style", "Fixed", "--enable_type_reduction", str(src)]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    config = sorted((OUT / "ort").glob("*.config"))
    return {"ok": proc.returncode == 0, "log_tail": proc.stdout[-800:] + proc.stderr[-800:],
            "files": {p.name: p.stat().st_size for p in sorted((OUT / "ort").glob("*.ort"))},
            "required_operators_config": "\n".join(l for l in config[0].read_text().splitlines() if not l.startswith("#")) if config else None}


def main(argv=None) -> int:
    torch.set_num_threads(2)
    OUT.mkdir(parents=True, exist_ok=True)
    model, cfg = load_chosen()
    head_path = OUT / "head_pairwise_v3.onnx"
    export_head(model, head_path)
    src = ARTIFACTS_DIR / "onnx"
    encoders = {}
    for name in (f"encoder_{ENCODER_ID}.int8.onnx", f"encoder_{ENCODER_ID}.onnx"):
        shutil.copy2(src / name, OUT / name)
        encoders[name] = OUT / name
    ctx = Context("image")
    report = {"date": str(date.today()), "head_checkpoint_sha256": sha256_file(WORK / "chosen_head.pt"),
              "parity_real_test": parity(model, head_path, ctx)}
    report["operators"] = {p.name: ops_of(p) for p in [head_path, *encoders.values()]}
    report["ort_mobile_conversion"] = to_ort([head_path, encoders[f"encoder_{ENCODER_ID}.int8.onnx"]])

    # latency (ONNX Runtime, CPU, 1 thread, this machine)
    head = session(head_path, 1)
    rng = np.random.default_rng(1)
    pool = [items for _, items in ctx.outfits["test"]]

    prepared = {n: arrays(ctx, [tuple(pool[k]) for k in rng.integers(len(pool), size=n)]) for n in (1, 100, 1000, 5000)}

    def run_head(n):
        items, slots, mask = prepared[n]
        head.run(None, {"items": items, "slots": slots, "mask": mask})

    report["latency_head_ms_1_thread"] = bench(run_head, (1, 100, 1000, 5000), repeats=10)
    report["latency_note"] = "head.run only, inputs already gathered from the embedding cache; ONNX Runtime CPU, 1 thread"
    for name, path in encoders.items():
        enc = session(path, 1)
        x = np.random.default_rng(2).standard_normal((1, 3, 224, 224)).astype(np.float32)
        report.setdefault("latency_encoder_ms_1_thread_1_image", {})[name] = bench(lambda n: enc.run(None, {"image": x}), (1,), repeats=15)["1"]
    report["sizes_bytes"] = {p.name: p.stat().st_size for p in [head_path, *encoders.values()]}
    report["cpu"] = "2-core Intel Xeon 2.1 GHz cloud workspace; phone numbers must be measured on device"

    # calibration statistics on VALIDATION (for z-scoring before mixing with v2)
    vex, _ = ctx.evalsets["valid"]
    women = ctx.segment_ids("valid", "womenswear")
    vt = [e.items for e in vex if e.outfit_id in women]
    vl = np.array([e.label for e in vex if e.outfit_id in women])
    _, vo = score_both(model, session(head_path, 2), ctx, vt)
    calibration = {"source": "womenswear validation examples (real outfits and their swaps)", "n": int(len(vo)),
                   "logit_mean": float(vo.mean()), "logit_std": float(vo.std()),
                   "positive_logit_median": float(np.median(vo[vl == 1])), "negative_logit_median": float(np.median(vo[vl == 0])),
                   "val_auc": float(auc(vl, vo))}
    manifest = {
        "schema": "wardrobe-visual-model-manifest/1",
        "model_id": f"sgv3-{ENCODER_ID}-{PREPROCESS_ID}-pairwise-{report['head_checkpoint_sha256'][:8]}",
        "model_version": MODEL_VERSION, "created": str(date.today()), "status": "research prototype, not for release",
        "intended_use": "re-rank Smart Generate v2 candidates for womenswear-first release; gender-neutral inputs",
        "encoder": {"file": f"encoder_{ENCODER_ID}.int8.onnx", "sha256": sha256_file(encoders[f"encoder_{ENCODER_ID}.int8.onnx"]),
                    "bytes": encoders[f"encoder_{ENCODER_ID}.int8.onnx"].stat().st_size, "encoder_id": ENCODER_ID,
                    "input": {"name": "image", "dtype": "float32", "shape": ["n", 3, 224, 224]},
                    "output": {"name": "embedding", "dtype": "float32", "shape": ["n", 512], "l2_normalized": True},
                    "reference_fp32": {"file": f"encoder_{ENCODER_ID}.onnx", "sha256": sha256_file(encoders[f"encoder_{ENCODER_ID}.onnx"])}},
        "preprocessing": {"id": PREPROCESS_ID, "steps": ["decode", "apply EXIF orientation", "flatten alpha onto white",
                                                         "pad shorter side with white to a centred square", "resize 224x224 bicubic",
                                                         "scale to [0,1]", "subtract mean, divide by std", "NCHW"],
                          "mean": [0.48145466, 0.4578275, 0.40821073], "std": [0.26862954, 0.26130258, 0.27577711],
                          "parity_fixture": "reports/results/preprocess_parity_fixture.json"},
        "head": {"file": head_path.name, "sha256": sha256_file(head_path), "bytes": head_path.stat().st_size, "architecture": "pairwise",
                 "parameters": sum(p.numel() for p in model.parameters()), "opset": OPSET,
                 "inputs": [{"name": "items", "dtype": "float32", "shape": ["batch", "n_items", 512]},
                            {"name": "slots", "dtype": "int64", "shape": ["batch", "n_items"], "values": "1-based index into slot_vocab, 0 = padding"},
                            {"name": "mask", "dtype": "bool", "shape": ["batch", "n_items"]}],
                 "output": {"name": "logit", "dtype": "float32", "shape": ["batch"], "meaning": "higher = more compatible; not a probability"},
                 "n_items_supported": [2, 5], "slot_vocab": SLOTS,
                 "app_category_to_slot": {"tops": "tops", "bottoms": "bottoms", "dresses": "dresses", "outerwear": "outerwear",
                                          "shoes": "shoes", "accessories": None}},
        "embedding_cache_key": {"encoder_id": ENCODER_ID, "preprocess_id": PREPROCESS_ID, "image_sha256": "of the stored photo file"},
        "calibration": calibration,
        "evaluation": {"report": "reports/polyvore_v3_womenswear_report.md", "womenswear_test_auc": 0.789, "womenswear_test_fitb": 0.655,
                       "note": "measured with fp32 encoder embeddings; int8 check in reports/results/export_v3_e2e.json"},
        "training_data": {"name": "Polyvore Outfits (disjoint), cleaned", "manifest": "reports/splits/polyvore_disjoint_clean_v1.json",
                          "licence": "academic / non-profit research only; do not ship in a commercial release"},
        "fallback": "Smart Generate v2 (model_v1.json + rules)",
    }
    write_json(REPORTS_DIR / "results" / "visual_model_manifest_v3.json", manifest)
    shutil.copy2(REPORTS_DIR / "results" / "visual_model_manifest_v3.json", OUT / "visual_model_manifest.json")
    write_json(REPORTS_DIR / "results" / "export_v3.json", report)
    p = report["parity_real_test"]
    print({k: v for k, v in p.items() if not k.startswith("womenswear")}, report["sizes_bytes"], report["ort_mobile_conversion"]["ok"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
