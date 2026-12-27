"""Generates the golden fixtures for the Dart Smart Generate v3 tests.

    python tool/generate_v3_fixtures.py --models <dir with the v3 .onnx files>

Needs numpy, pillow and onnxruntime. The reference preprocessing below is the
same as ml/visual/src/visualml/images.py (pad-white-224-bicubic-v1). All input
pictures are drawn here (synthetic), so they can be committed.

Writes:
  test/fixtures/smart_generate_v3/*.png|*.jpg  inputs and expected 224 x 224 squares
  test/fixtures/smart_generate_v3/expected.json  sizes, sample tensor values
  integration_test/smart_generate_v3_fixture.dart  embedding / head references
"""

from __future__ import annotations

import argparse
import base64
import io
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageOps

ROOT = Path(__file__).resolve().parents[1]
FIX = ROOT / "test" / "fixtures" / "smart_generate_v3"
MEAN = np.array([0.48145466, 0.4578275, 0.40821073], np.float32)
STD = np.array([0.26862954, 0.26130258, 0.27577711], np.float32)


def reference_square(data: bytes) -> np.ndarray:
    image = Image.open(io.BytesIO(data))
    image.load()
    image = ImageOps.exif_transpose(image)
    if image.mode in ("RGBA", "LA") or (image.mode == "P" and "transparency" in image.info):
        rgba = image.convert("RGBA")
        background = Image.new("RGBA", rgba.size, (255, 255, 255, 255))
        image = Image.alpha_composite(background, rgba)
    image = image.convert("RGB")
    w, h = image.size
    side = max(w, h)
    canvas = Image.new("RGB", (side, side), (255, 255, 255))
    canvas.paste(image, ((side - w) // 2, (side - h) // 2))
    return np.asarray(canvas.resize((224, 224), Image.Resampling.BICUBIC), dtype=np.uint8)


def tensor(square: np.ndarray) -> np.ndarray:
    return np.moveaxis((square.astype(np.float32) / 255.0 - MEAN) / STD, -1, 0)[None].copy()


def png(image: Image.Image) -> bytes:
    buffer = io.BytesIO()
    image.save(buffer, format="PNG")
    return buffer.getvalue()


def garment(size, colour, rng, mode="RGBA"):
    w, h = size
    image = Image.new(mode, size, (0, 0, 0, 0) if mode == "RGBA" else (250, 250, 248))
    draw = ImageDraw.Draw(image)
    draw.polygon([(w * 0.2, h * 0.1), (w * 0.8, h * 0.1), (w * 0.95, h * 0.3), (w * 0.8, h * 0.35), (w * 0.8, h * 0.95),
                  (w * 0.2, h * 0.95), (w * 0.2, h * 0.35), (w * 0.05, h * 0.3)], fill=colour)
    for _ in range(40):  # stripes and dots: fine detail exercises the resampling
        x, y = int(rng.integers(0, w)), int(rng.integers(0, h))
        draw.ellipse((x, y, x + 6, y + 6), fill=tuple(int(c) for c in rng.integers(0, 256, 3)) + ((255,) if mode == "RGBA" else ()))
    for y in range(int(h * 0.4), int(h * 0.9), 9):
        draw.line((w * 0.25, y, w * 0.75, y), fill=(255, 255, 255) + ((180,) if mode == "RGBA" else ()), width=2)
    return image


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--models", required=True)
    args = parser.parse_args()
    import onnxruntime as ort

    FIX.mkdir(parents=True, exist_ok=True)
    rng = np.random.default_rng(2026)
    cases = {}
    inputs = {
        "rgba_tall": png(garment((180, 260), (40, 70, 150, 255), rng)),
        "rgb_wide": png(garment((300, 170), (190, 60, 50), rng, "RGB")),
        "small_upscale": png(garment((40, 30), (20, 120, 90, 255), rng)),
    }
    # JPEG with EXIF orientation 6 (rotate 90 degrees clockwise on display)
    exif = Image.Exif()
    exif[0x0112] = 6
    buffer = io.BytesIO()
    garment((260, 160), (230, 200, 60), rng, "RGB").save(buffer, format="JPEG", quality=92, exif=exif)
    inputs["jpeg_exif6"] = buffer.getvalue()
    for name, data in inputs.items():
        ext = "jpg" if name.startswith("jpeg") else "png"
        (FIX / f"{name}.{ext}").write_bytes(data)
        square = reference_square(data)
        Image.fromarray(square).save(FIX / f"{name}_expected_224.png")
        t = tensor(square)
        cases[name] = {"input": f"{name}.{ext}", "expected_square": f"{name}_expected_224.png",
                       "tensor_samples": {str(i): float(t.reshape(-1)[i]) for i in (0, 1, 777, 50176, 100352, 150527)},
                       "exact_decode": ext == "png"}
    (FIX / "expected.json").write_text(json.dumps({"preprocess_id": "pad-white-224-bicubic-v1", "cases": cases}, indent=1))

    models = Path(args.models)
    enc = ort.InferenceSession(str(models / "encoder_tinyclip-vit40m32-laion400m.int8.onnx"), providers=["CPUExecutionProvider"])
    head = ort.InferenceSession(str(models / "head_pairwise_v3.onnx"), providers=["CPUExecutionProvider"])
    parity_png = png(garment((220, 300), (120, 30, 60, 255), rng))
    emb = enc.run(None, {"image": tensor(reference_square(parity_png))})[0][0]
    vectors = rng.standard_normal((4, 3, 512)).astype(np.float32)
    vectors /= np.linalg.norm(vectors, axis=-1, keepdims=True)
    slots = np.array([[1, 2, 5], [3, 5, 0], [1, 2, 5], [3, 5, 4]], np.int64)
    width = 3
    items = np.zeros((4, width, 512), np.float32)
    for b in range(4):
        n = int((slots[b] > 0).sum())
        items[b, :n] = vectors[b, :n]
    mask = slots > 0
    logits = head.run(None, {"items": items, "slots": slots, "mask": mask})[0]

    def dart_list(values):
        return "[" + ", ".join(f"{float(v):.7g}" for v in values) + "]"

    lines = [
        "// GENERATED by tool/generate_v3_fixtures.py. Do not edit.",
        "// Synthetic garment picture and reference outputs of the Python / ONNX Runtime",
        "// pipeline, used by integration_test/smart_generate_v3_device_test.dart.",
        "",
        f"const parityPngBase64 = '{base64.b64encode(parity_png).decode()}';",
        "",
        f"const parityEmbeddingInt8 = <double>{dart_list(emb)};",
        "",
        "const headItems = <double>" + dart_list(items.reshape(-1)) + ";",
        "",
        "const headSlots = <int>[" + ", ".join(str(int(v)) for v in slots.reshape(-1)) + "];",
        "",
        f"const headBatch = 4;\nconst headWidth = {width};",
        "",
        f"const headExpectedLogits = <double>{dart_list(logits)};",
        "",
    ]
    out = ROOT / "integration_test" / "smart_generate_v3_fixture.dart"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(lines))
    print("fixtures written", list(cases), "logits", logits)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
