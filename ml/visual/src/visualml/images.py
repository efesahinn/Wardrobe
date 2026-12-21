"""Image loading and preprocessing shared by training and (later) the app.

The app must reproduce PREPROCESS_ID exactly; see reports/integration_contract.md.

pad-white-224-bicubic-v1:
  1. decode, apply the EXIF orientation tag
  2. flatten transparency onto white
  3. pad the shorter side with white to a centred square (no garment pixel is cropped)
  4. resize to 224 x 224 with bicubic filtering
  5. scale to [0, 1], subtract the encoder mean, divide by the encoder std, layout CHW

A centre-crop variant exists only so the choice can be compared on real photos.
"""

from __future__ import annotations

import io
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps

PREPROCESS_ID = "pad-white-224-bicubic-v1"
CROP_PREPROCESS_ID = "center-crop-224-bicubic-v1"
SIZE = 224
WHITE = (255, 255, 255)


class ImageDecodeError(ValueError):
    pass


def load_image(source: bytes | str | Path) -> Image.Image:
    try:
        if isinstance(source, (bytes, bytearray)):
            image = Image.open(io.BytesIO(source))
        else:
            image = Image.open(source)
        image.load()
    except Exception as error:  # PIL raises many types for broken files
        raise ImageDecodeError(str(error)) from error
    image = ImageOps.exif_transpose(image)
    if image.mode in ("RGBA", "LA") or (image.mode == "P" and "transparency" in image.info):
        rgba = image.convert("RGBA")
        background = Image.new("RGBA", rgba.size, WHITE + (255,))
        image = Image.alpha_composite(background, rgba)
    return image.convert("RGB")


def pad_to_square(image: Image.Image, fill=WHITE) -> Image.Image:
    width, height = image.size
    side = max(width, height)
    canvas = Image.new("RGB", (side, side), fill)
    canvas.paste(image, ((side - width) // 2, (side - height) // 2))
    return canvas


def center_crop_square(image: Image.Image) -> Image.Image:
    width, height = image.size
    side = min(width, height)
    left, top = (width - side) // 2, (height - side) // 2
    return image.crop((left, top, left + side, top + side))


def to_square_uint8(image: Image.Image, mode: str = "pad", size: int = SIZE) -> np.ndarray:
    square = pad_to_square(image) if mode == "pad" else center_crop_square(image)
    square = square.resize((size, size), Image.Resampling.BICUBIC)
    return np.asarray(square, dtype=np.uint8)


def normalize(pixels: np.ndarray, mean, std) -> np.ndarray:
    """uint8 HWC or NHWC -> float32 CHW or NCHW, normalized."""
    array = pixels.astype(np.float32) / 255.0
    array = (array - np.asarray(mean, dtype=np.float32)) / np.asarray(std, dtype=np.float32)
    return np.moveaxis(array, -1, -3).copy()


def preprocess(source, mean, std, mode: str = "pad") -> np.ndarray:
    return normalize(to_square_uint8(load_image(source), mode), mean, std)


def image_stats(image: Image.Image) -> dict:
    """Cheap quality signals used by the dataset audit."""
    width, height = image.size
    small = np.asarray(image.resize((64, 64), Image.Resampling.BILINEAR), dtype=np.float32)
    border = np.concatenate([small[0], small[-1], small[:, 0], small[:, -1]])
    near_white = float(np.mean(np.all(border > 235, axis=1)))
    return {
        "width": width,
        "height": height,
        "aspect": round(width / height, 3) if height else None,
        "white_border_fraction": round(near_white, 3),
        "mean_brightness": round(float(small.mean()), 1),
        "std_brightness": round(float(small.std()), 1),
    }
