import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Preprocessing id `pad-white-224-bicubic-v1` of the Smart Generate v3
/// visual model. Must reproduce `ml/visual/src/visualml/images.py`:
///
/// 1. decode, apply the EXIF orientation;
/// 2. flatten transparency onto white (Pillow `alpha_composite` arithmetic);
/// 3. pad the shorter side with white to a centred square;
/// 4. resize to 224 x 224 with Pillow's 8-bit bicubic resampling
///    (a = -0.5, antialiased when reducing, 22-bit fixed point);
/// 5. scale to [0, 1], subtract the mean, divide by the std, NCHW.
///
/// Steps 2-4 are bit-exact ports of Pillow (verified in Python against
/// Pillow and pinned by golden files in test/fixtures/smart_generate_v3).
/// JPEG decoding itself may differ from libjpeg by a few levels; the
/// embedding parity target (cosine >= 0.99) covers that.
class VisualImagePreprocessor {
  const VisualImagePreprocessor({
    this.size = 224,
    this.mean = const [0.48145466, 0.4578275, 0.40821073],
    this.std = const [0.26862954, 0.26130258, 0.27577711],
  });

  static const id = 'pad-white-224-bicubic-v1';

  final int size;
  final List<double> mean;
  final List<double> std;

  /// Returns the square RGB image (size x size x 3, row major) or throws a
  /// [FormatException] when the bytes are not a decodable image.
  RgbImage squareRgb(Uint8List encoded) {
    final decoded = img.decodeImage(encoded);
    if (decoded == null) throw const FormatException('Unreadable image.');
    final oriented = img.bakeOrientation(decoded);
    // Never pass `alpha:` here: for an image that already has 4 channels,
    // `convert(alpha: ...)` overwrites the existing alpha channel, which
    // turns transparent backgrounds black. A missing alpha channel is
    // filled with the format maximum (opaque) by default.
    final rgba = oriented
        .convert(format: img.Format.uint8, numChannels: 4)
        .getBytes(order: img.ChannelOrder.rgba);
    final rgb = flattenOnWhite(rgba, oriented.width, oriented.height);
    final square = padToSquare(rgb);
    return resizeBicubic(square, size, size);
  }

  /// Float32 NCHW tensor data for one image (3 x size x size).
  Float32List tensor(Uint8List encoded) => normalize(squareRgb(encoded));

  Float32List normalize(RgbImage image) {
    final plane = image.width * image.height;
    final out = Float32List(3 * plane);
    final pixels = image.pixels;
    for (var i = 0; i < plane; i++) {
      for (var c = 0; c < 3; c++) {
        out[c * plane + i] = (pixels[i * 3 + c] / 255.0 - mean[c]) / std[c];
      }
    }
    return out;
  }
}

class RgbImage {
  RgbImage(this.width, this.height, this.pixels)
    : assert(pixels.length == width * height * 3);

  final int width;
  final int height;
  final Uint8List pixels;
}

int _shiftForDiv255(int a) => ((a >> 8) + a) >> 8;

/// Pillow `Image.alpha_composite(white, image).convert('RGB')`.
RgbImage flattenOnWhite(Uint8List rgba, int width, int height) {
  final out = Uint8List(width * height * 3);
  for (var i = 0; i < width * height; i++) {
    final a = rgba[i * 4 + 3];
    // Destination is opaque white: out alpha is always 255 * 255.
    final coef1 = (a * 255 * 255 * 128) ~/ (a * 255 + 255 * (255 - a));
    final coef2 = 255 * 128 - coef1;
    for (var c = 0; c < 3; c++) {
      final tmp = rgba[i * 4 + c] * coef1 + 255 * coef2;
      out[i * 3 + c] = _shiftForDiv255(tmp + (0x80 << 7)) >> 7;
    }
  }
  return RgbImage(width, height, out);
}

RgbImage padToSquare(RgbImage image) {
  final side = image.width > image.height ? image.width : image.height;
  if (side == image.width && side == image.height) return image;
  final out = Uint8List(side * side * 3)..fillRange(0, side * side * 3, 255);
  final x0 = (side - image.width) ~/ 2;
  final y0 = (side - image.height) ~/ 2;
  for (var y = 0; y < image.height; y++) {
    final src = y * image.width * 3;
    final dst = ((y + y0) * side + x0) * 3;
    out.setRange(dst, dst + image.width * 3, image.pixels, src);
  }
  return RgbImage(side, side, out);
}

const _precisionBits = 32 - 8 - 2;

double _bicubic(double x) {
  const a = -0.5;
  final v = x.abs();
  if (v < 1.0) return ((a + 2.0) * v - (a + 3.0)) * v * v + 1;
  if (v < 2.0) return (((v - 5) * v + 8) * v - 4) * a;
  return 0.0;
}

class _Coefficients {
  _Coefficients(this.bounds, this.weights);
  final List<int> bounds; // [xmin, count] per output pixel
  final List<Int64List> weights;
}

_Coefficients _coefficients(int inSize, int outSize) {
  final scale = inSize / outSize;
  final filterScale = scale < 1.0 ? 1.0 : scale;
  final support = 2.0 * filterScale;
  final ss = 1.0 / filterScale;
  final bounds = <int>[];
  final weights = <Int64List>[];
  for (var xx = 0; xx < outSize; xx++) {
    final center = (xx + 0.5) * scale;
    var xmin = (center - support + 0.5).toInt();
    if (xmin < 0) xmin = 0;
    var xmax = (center + support + 0.5).toInt();
    if (xmax > inSize) xmax = inSize;
    xmax -= xmin;
    final k = List<double>.filled(xmax, 0);
    var ww = 0.0;
    for (var x = 0; x < xmax; x++) {
      final w = _bicubic((x + xmin - center + 0.5) * ss);
      k[x] = w;
      ww += w;
    }
    final fixed = Int64List(xmax);
    for (var x = 0; x < xmax; x++) {
      final w = ww != 0 ? k[x] / ww : k[x];
      fixed[x] = w >= 0
          ? (0.5 + w * (1 << _precisionBits)).toInt()
          : (-0.5 + w * (1 << _precisionBits)).toInt();
    }
    bounds
      ..add(xmin)
      ..add(xmax);
    weights.add(fixed);
  }
  return _Coefficients(bounds, weights);
}

int _clip8(int value) {
  final v = value >> _precisionBits;
  return v < 0 ? 0 : (v > 255 ? 255 : v);
}

/// Pillow `Image.resize((w, h), Image.Resampling.BICUBIC)` for RGB 8-bit:
/// horizontal pass first, then vertical, each rounded to 8 bits.
RgbImage resizeBicubic(RgbImage image, int outWidth, int outHeight) {
  var current = image;
  if (current.width != outWidth) {
    final c = _coefficients(current.width, outWidth);
    final out = Uint8List(outWidth * current.height * 3);
    for (var y = 0; y < current.height; y++) {
      final row = y * current.width * 3;
      for (var xx = 0; xx < outWidth; xx++) {
        final xmin = c.bounds[xx * 2];
        final count = c.bounds[xx * 2 + 1];
        final k = c.weights[xx];
        for (var ch = 0; ch < 3; ch++) {
          var ss = 1 << (_precisionBits - 1);
          for (var x = 0; x < count; x++) {
            ss += current.pixels[row + (x + xmin) * 3 + ch] * k[x];
          }
          out[(y * outWidth + xx) * 3 + ch] = _clip8(ss);
        }
      }
    }
    current = RgbImage(outWidth, current.height, out);
  }
  if (current.height != outHeight) {
    final c = _coefficients(current.height, outHeight);
    final out = Uint8List(outWidth * outHeight * 3);
    for (var yy = 0; yy < outHeight; yy++) {
      final ymin = c.bounds[yy * 2];
      final count = c.bounds[yy * 2 + 1];
      final k = c.weights[yy];
      for (var xx = 0; xx < outWidth; xx++) {
        for (var ch = 0; ch < 3; ch++) {
          var ss = 1 << (_precisionBits - 1);
          for (var y = 0; y < count; y++) {
            ss += current.pixels[((y + ymin) * outWidth + xx) * 3 + ch] * k[y];
          }
          out[(yy * outWidth + xx) * 3 + ch] = _clip8(ss);
        }
      }
    }
    current = RgbImage(outWidth, outHeight, out);
  }
  return current;
}
