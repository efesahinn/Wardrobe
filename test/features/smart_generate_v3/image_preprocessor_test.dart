import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wardrobe_plus/features/smart_generate_v3/domain/image_preprocessor.dart';

// Golden files come from tool/generate_v3_fixtures.py (Pillow reference of
// pad-white-224-bicubic-v1, the preprocessing the model was trained with).
const _dir = 'test/fixtures/smart_generate_v3';
const _mean = [0.48145466, 0.4578275, 0.40821073];
const _std = [0.26862954, 0.26130258, 0.27577711];

Uint8List _bytes(String name) => File('$_dir/$name').readAsBytesSync();

Uint8List _expectedPixels(String name) {
  final decoded = img.decodePng(_bytes(name))!;
  return decoded
      .convert(format: img.Format.uint8, numChannels: 3)
      .getBytes(order: img.ChannelOrder.rgb);
}

void main() {
  final expected =
      jsonDecode(File('$_dir/expected.json').readAsStringSync())
          as Map<String, dynamic>;
  final cases = expected['cases'] as Map<String, dynamic>;
  const pre = VisualImagePreprocessor(mean: _mean, std: _std);

  test('fixtures use the manifest preprocessing id', () {
    expect(expected['preprocess_id'], VisualImagePreprocessor.id);
  });

  for (final entry in cases.entries) {
    final spec = entry.value as Map<String, dynamic>;
    if (spec['exact_decode'] != true) continue;
    test('${entry.key}: 224 x 224 square is bit-exact with Pillow', () {
      final square = pre.squareRgb(_bytes(spec['input'] as String));
      expect(square.width, 224);
      expect(square.height, 224);
      final reference = _expectedPixels(spec['expected_square'] as String);
      var differing = 0;
      for (var i = 0; i < reference.length; i++) {
        if (reference[i] != square.pixels[i]) differing++;
      }
      expect(differing, 0);
    });

    test('${entry.key}: normalized NCHW tensor matches the reference', () {
      final tensor = pre.tensor(_bytes(spec['input'] as String));
      expect(tensor.length, 3 * 224 * 224);
      final samples = spec['tensor_samples'] as Map<String, dynamic>;
      for (final sample in samples.entries) {
        expect(
          tensor[int.parse(sample.key)],
          closeTo((sample.value as num).toDouble(), 1e-5),
          reason: 'index ${sample.key}',
        );
      }
    });
  }

  test('JPEG with EXIF orientation is rotated and close to Pillow', () {
    // JPEG decoders may differ by a few levels (IDCT and chroma upsampling),
    // so this is a tolerance check; orientation errors would be far larger.
    final spec = cases['jpeg_exif6'] as Map<String, dynamic>;
    final square = pre.squareRgb(_bytes(spec['input'] as String));
    final reference = _expectedPixels(spec['expected_square'] as String);
    expect(square.width, 224);
    var total = 0;
    for (var i = 0; i < reference.length; i++) {
      total += (reference[i] - square.pixels[i]).abs();
    }
    expect(total / reference.length, lessThan(3.0));
    // Displayed portrait (EXIF 6): white bars on the left and right.
    final left = (112 * 224 + 5) * 3;
    expect(square.pixels.sublist(left, left + 3), everyElement(255));
  });

  test('alpha is flattened onto white with Pillow rounding', () {
    // Reference values from Image.alpha_composite(white, rgba) in Pillow.
    const samples = [
      // alpha, value, expected
      [0, 0, 255], [1, 0, 254], [64, 0, 191], [64, 100, 216],
      [128, 0, 127], [128, 100, 177], [200, 100, 133], [254, 0, 1],
      [254, 100, 101], [255, 100, 100], [255, 255, 255],
    ];
    final rgba = Uint8List(samples.length * 4);
    for (var i = 0; i < samples.length; i++) {
      rgba
        ..[i * 4] = samples[i][1]
        ..[i * 4 + 1] = samples[i][1]
        ..[i * 4 + 2] = samples[i][1]
        ..[i * 4 + 3] = samples[i][0];
    }
    final flat = flattenOnWhite(rgba, samples.length, 1);
    for (var i = 0; i < samples.length; i++) {
      expect(flat.pixels[i * 3], samples[i][2], reason: 'case ${samples[i]}');
    }
  });

  test('keeps the alpha channel of RGBA photos (transparent becomes white)',
      () {
    // Fully transparent black pixels: if the decoder's alpha were dropped
    // or overwritten, these would come out black instead of white.
    final transparent = img.Image(width: 16, height: 12, numChannels: 4);
    final half = img.Image(width: 16, height: 12, numChannels: 4)
      ..clear(img.ColorRgba8(0, 0, 0, 128));
    final square = pre.squareRgb(img.encodePng(transparent));
    expect(square.pixels, everyElement(255));
    final grey = pre.squareRgb(img.encodePng(half));
    // Pillow: alpha 128 over white -> 127; padding stays white.
    expect(grey.pixels.sublist((112 * 224 + 112) * 3, (112 * 224 + 113) * 3),
        everyElement(127));
  });

  test('pads the short side with white, centred like Pillow paste', () {
    final wide = RgbImage(4, 1, Uint8List.fromList(List.filled(12, 0)));
    final square = padToSquare(wide);
    expect(square.width, 4);
    expect(square.height, 4);
    // (4 - 1) ~/ 2 = 1 white row on top, the image on row 1.
    expect(square.pixels.sublist(0, 12), everyElement(255));
    expect(square.pixels.sublist(12, 24), everyElement(0));
    expect(square.pixels.sublist(24), everyElement(255));
  });

  test('normalizes to CLIP mean and std in channel-first order', () {
    final image = RgbImage(1, 1, Uint8List.fromList([255, 0, 128]));
    final tensor = pre.normalize(image);
    expect(tensor[0], closeTo((1 - _mean[0]) / _std[0], 1e-6));
    expect(tensor[1], closeTo((0 - _mean[1]) / _std[1], 1e-6));
    expect(tensor[2], closeTo((128 / 255 - _mean[2]) / _std[2], 1e-6));
  });

  test('rejects bytes that are not an image', () {
    expect(
      () => pre.tensor(Uint8List.fromList([1, 2, 3])),
      throwsA(anything),
    );
  });
}
