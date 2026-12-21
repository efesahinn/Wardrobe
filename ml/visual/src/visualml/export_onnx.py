"""ONNX export for on-device inference, with parity checks.

* encoder_<id>.onnx: input `image` float32 [N, 3, 224, 224] (already
  preprocessed, see images.py), output `embedding` float32 [N, D],
  L2-normalized inside the graph.
* encoder_<id>.int8.onnx: dynamic int8 quantization of MatMul/Gemm weights.
* head_<name>.onnx: inputs `items` float32 [B, N, D], `slots` int64 [B, N],
  `mask` bool [B, N]; output `logit` float32 [B]. B and N are dynamic.

Files go to artifacts/onnx/ (git-ignored: weights are not committed). A
manifest with sizes, SHA-256, parity and latency is written next to them and
copied into reports/results/.

    python -m visualml.export_onnx --encoder tinyclip-vit40m32-laion400m [--head-state PATH --head set_pool]
"""

from __future__ import annotations

import argparse
import os
import time
from pathlib import Path

import numpy as np

from .common import ARTIFACTS_DIR, REPORTS_DIR, sha256_file, write_json
from .images import normalize


class OnnxImageEncoder:
    def __init__(self, path, mean, std, threads: int = 2):
        import onnxruntime as ort

        options = ort.SessionOptions()
        options.intra_op_num_threads = threads
        self.session = ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])
        self.mean, self.std = mean, std

    def encode_uint8(self, pixels, batch_size: int = 32):
        out = [self.session.run(None, {"image": normalize(pixels[i : i + batch_size], self.mean, self.std)})[0]
               for i in range(0, len(pixels), batch_size)]
        return np.concatenate(out)


def export_encoder(encoder, out_dir: Path) -> dict:
    import torch
    from onnxruntime.quantization import QuantType, quantize_dynamic

    class Normalized(torch.nn.Module):
        def __init__(self, tower):
            super().__init__()
            self.tower = tower

        def forward(self, image):
            y = self.tower(image)
            return y / y.norm(dim=-1, keepdim=True)

    out_dir.mkdir(parents=True, exist_ok=True)
    fp32 = out_dir / f"encoder_{encoder.encoder_id}.onnx"
    int8 = out_dir / f"encoder_{encoder.encoder_id}.int8.onnx"
    module = Normalized(encoder.torch_module).eval()
    torch.onnx.export(module, torch.randn(1, 3, 224, 224), str(fp32), input_names=["image"], output_names=["embedding"],
                      dynamic_axes={"image": {0: "n"}, "embedding": {0: "n"}}, opset_version=17, dynamo=False)
    quantize_dynamic(str(fp32), str(int8), weight_type=QuantType.QInt8, op_types_to_quantize=["MatMul", "Gemm"])
    rng = np.random.default_rng(0)
    pixels = rng.integers(0, 256, size=(8, 224, 224, 3), dtype=np.uint8)
    reference = encoder.encode_uint8(pixels)
    info = {}
    for name, path in (("fp32", fp32), ("int8", int8)):
        runner = OnnxImageEncoder(path, encoder.mean, encoder.std, threads=1)
        got = runner.encode_uint8(pixels)
        cosine = (got * reference).sum(1)
        timings = []
        one = pixels[:1]
        runner.encode_uint8(one)
        for _ in range(15):
            started = time.perf_counter()
            runner.encode_uint8(one)
            timings.append((time.perf_counter() - started) * 1000)
        info[name] = {"file": path.name, "bytes": os.path.getsize(path), "sha256": sha256_file(path),
                      "parity_cosine_vs_pytorch_on_noise": {"mean": round(float(cosine.mean()), 5), "min": round(float(cosine.min()), 5)},
                      "latency_ms_1_image_1_thread_median": round(float(np.median(timings)), 2)}
    return info


def export_head(model, in_dim: int, n_slots: int, out_path: Path, n_items: int = 4) -> dict:
    import onnxruntime as ort
    import torch

    model.eval()
    x = torch.randn(3, n_items, in_dim)
    c = torch.randint(1, n_slots + 1, (3, n_items))
    m = torch.ones(3, n_items, dtype=torch.bool)
    m[0, -1] = False
    out_path.parent.mkdir(parents=True, exist_ok=True)
    torch.onnx.export(model, (x, c, m), str(out_path), input_names=["items", "slots", "mask"], output_names=["logit"],
                      dynamic_axes={"items": {0: "b", 1: "n"}, "slots": {0: "b", 1: "n"}, "mask": {0: "b", 1: "n"}, "logit": {0: "b"}},
                      opset_version=17, dynamo=False)
    session = ort.InferenceSession(str(out_path), providers=["CPUExecutionProvider"])
    checks = []
    for n in (2, 3, 4, 5):
        xb, cb = torch.randn(5, n, in_dim), torch.randint(1, n_slots + 1, (5, n))
        mb = torch.ones(5, n, dtype=torch.bool)
        with torch.inference_mode():
            want = model(xb, cb, mb).numpy()
        got = session.run(None, {"items": xb.numpy(), "slots": cb.numpy(), "mask": mb.numpy()})[0]
        checks.append(float(np.abs(want - got).max()))
    return {"file": out_path.name, "bytes": os.path.getsize(out_path), "sha256": sha256_file(out_path),
            "max_abs_logit_difference_vs_pytorch_for_2_to_5_items": max(checks)}


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Export encoder (and optionally a trained head) to ONNX")
    parser.add_argument("--encoder", default="tinyclip-vit40m32-laion400m")
    parser.add_argument("--head", default=None, help="head type of --head-state")
    parser.add_argument("--head-state", default=None)
    parser.add_argument("--head-config", default=None)
    parser.add_argument("--out-dir", default=str(ARTIFACTS_DIR / "onnx"))
    args = parser.parse_args(argv)
    from .encoders import load_encoder

    encoder = load_encoder(args.encoder, threads=2)
    manifest = {"encoder_id": args.encoder, "encoder": export_encoder(encoder, Path(args.out_dir))}
    if args.head and args.head_state:
        import torch

        from .common import load_json, visual_config
        from .models import build_head

        meta = load_json(args.head_config) if args.head_config else {}
        model = build_head(args.head, encoder.embed_dim, meta.get("n_slots", 5), visual_config()["head"])
        model.load_state_dict(torch.load(args.head_state, map_location="cpu", weights_only=True))
        manifest["head"] = export_head(model, encoder.embed_dim, meta.get("n_slots", 5), Path(args.out_dir) / f"head_{args.head}.onnx")
    write_json(Path(args.out_dir) / "manifest.json", manifest)
    write_json(REPORTS_DIR / "results" / f"onnx_export_{args.encoder}.json", manifest)
    print(manifest)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
