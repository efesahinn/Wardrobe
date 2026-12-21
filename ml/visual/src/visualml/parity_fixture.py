"""Writes a preprocessing / embedding parity fixture for a future Dart port.

The input is a SYNTHETIC picture drawn here (a garment-like shape on a
non-square canvas with a transparent background), so it can be committed. The fixture stores the expected 224 x 224 square (as a SHA-256) and
the reference embeddings from the PyTorch encoder and the int8 ONNX encoder.

    python -m visualml.parity_fixture [--onnx-int8 PATH]
"""

from __future__ import annotations

import argparse
import io
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from .common import REPORTS_DIR, VISUAL_ROOT, sha256_bytes, write_json
from .images import PREPROCESS_ID, load_image, to_square_uint8

FIXTURE_IMAGE = VISUAL_ROOT / "tests" / "fixtures" / "parity_input.png"


def draw_fixture() -> bytes:
    image = Image.new("RGBA", (300, 420), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.polygon([(60, 40), (240, 40), (280, 120), (230, 140), (230, 400), (70, 400), (70, 140), (20, 120)], fill=(32, 64, 160, 255))
    draw.rectangle((140, 40, 160, 400), fill=(230, 230, 230, 255))
    draw.ellipse((120, 180, 180, 240), fill=(200, 40, 40, 255))
    buffer = io.BytesIO()
    image.save(buffer, format="PNG")
    return buffer.getvalue()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Parity fixture for the preprocessing contract")
    parser.add_argument("--encoder", default="tinyclip-vit40m32-laion400m")
    parser.add_argument("--onnx-int8", default=None)
    args = parser.parse_args(argv)
    data = draw_fixture()
    FIXTURE_IMAGE.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE_IMAGE.write_bytes(data)
    square = to_square_uint8(load_image(data), "pad")
    from .encoders import load_encoder

    encoder = load_encoder(args.encoder, threads=1)
    reference = encoder.encode_uint8(square[None])[0]
    fixture = {"note": "synthetic input image, safe to commit", "input": str(Path("tests/fixtures/parity_input.png")),
               "input_sha256": sha256_bytes(data), "preprocess_id": PREPROCESS_ID,
               "square_uint8_sha256": sha256_bytes(square.tobytes()), "square_shape": list(square.shape),
               "square_mean_rgb": [round(float(v), 3) for v in square.reshape(-1, 3).mean(0)],
               "encoder_id": args.encoder, "embedding_pytorch_fp32": [round(float(v), 6) for v in reference],
               "acceptance": "a port of the preprocessing passes if, run through the same ONNX file, its embedding has cosine >= 0.99 with the matching reference (embedding_onnx_int8 for the int8 model, embedding_pytorch_fp32 for fp32)"}
    if args.onnx_int8:
        from .export_onnx import OnnxImageEncoder

        int8 = OnnxImageEncoder(args.onnx_int8, encoder.mean, encoder.std, threads=1).encode_uint8(square[None])[0]
        fixture["embedding_onnx_int8"] = [round(float(v), 6) for v in int8]
        fixture["cosine_int8_vs_fp32"] = round(float(np.dot(int8, reference)), 5)
    write_json(REPORTS_DIR / "results" / "preprocess_parity_fixture.json", fixture, indent=1)
    print({k: v for k, v in fixture.items() if not k.startswith("embedding")})
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
