import io

import numpy as np
from PIL import Image

from visualml.images import PREPROCESS_ID, load_image, normalize, pad_to_square, preprocess, to_square_uint8

MEAN, STD = (0.5, 0.5, 0.5), (0.25, 0.25, 0.25)


def _bytes(image, fmt="PNG", **kw):
    buffer = io.BytesIO()
    image.save(buffer, format=fmt, **kw)
    return buffer.getvalue()


def test_pad_keeps_whole_garment_and_centres_it():
    image = Image.new("RGB", (100, 200), (255, 0, 0))
    square = pad_to_square(image)
    assert square.size == (200, 200)
    pixels = np.asarray(square)
    assert (pixels[:, 50:150] == [255, 0, 0]).all()  # nothing cropped
    assert (pixels[:, :50] == 255).all() and (pixels[:, 150:] == 255).all()  # white padding


def test_transparency_becomes_white():
    image = Image.new("RGBA", (10, 10), (0, 0, 0, 0))
    assert (np.asarray(load_image(_bytes(image))) == 255).all()


def test_exif_orientation_is_applied():
    image = Image.new("RGB", (40, 20), (0, 0, 255))
    exif = Image.Exif()
    exif[0x0112] = 6  # rotate 90 degrees on display
    loaded = load_image(_bytes(image, "JPEG", exif=exif))
    assert loaded.size == (20, 40)


def test_preprocess_shape_and_normalization():
    image = Image.new("RGB", (64, 32), (128, 128, 128))
    out = preprocess(_bytes(image), MEAN, STD)
    assert out.shape == (3, 224, 224) and out.dtype == np.float32
    assert PREPROCESS_ID == "pad-white-224-bicubic-v1"


def test_normalize_batch_layout():
    batch = np.zeros((2, 224, 224, 3), dtype=np.uint8)
    out = normalize(batch, MEAN, STD)
    assert out.shape == (2, 3, 224, 224)
    assert np.allclose(out, -2.0)


def test_crop_mode_differs_from_pad():
    image = Image.new("RGB", (100, 200), (255, 0, 0))
    assert not np.array_equal(to_square_uint8(image, "pad"), to_square_uint8(image, "crop"))
