import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:wardrobe_plus/features/smart_generate_v3/domain/visual_model_manifest.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/domain/visual_reranker.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

/// The committed manifest of the validated model.
VisualModelManifest committedManifest() => VisualModelManifest.fromJson(
  jsonDecode(File(VisualModelManifest.asset).readAsStringSync())
      as Map<String, dynamic>,
);

ClothingItem garment(
  String id,
  ClothingCategory category, {
  String color = 'Black',
  ClothingSeason season = ClothingSeason.allSeasons,
  String? style,
  String? imageReference,
}) => ClothingItem(
  id: id,
  name: id,
  category: category,
  color: color,
  season: season,
  style: style,
  imageReference: imageReference,
);

/// A small womenswear-first wardrobe with many valid combinations.
List<ClothingItem> sampleWardrobe() => [
  for (var i = 0; i < 6; i++)
    garment('top-$i', ClothingCategory.tops, color: _colors[i % 6]),
  for (var i = 0; i < 5; i++)
    garment('bottom-$i', ClothingCategory.bottoms, color: _colors[(i + 2) % 6]),
  for (var i = 0; i < 3; i++)
    garment('dress-$i', ClothingCategory.dresses, color: _colors[(i + 4) % 6]),
  for (var i = 0; i < 4; i++)
    garment('shoes-$i', ClothingCategory.shoes, color: _colors[(i + 1) % 6]),
  for (var i = 0; i < 2; i++)
    garment('coat-$i', ClothingCategory.outerwear, color: _colors[i]),
  garment('bag', ClothingCategory.accessories),
];

const _colors = ['Black', 'White', 'Beige', 'Navy', 'Red', 'Grey'];

/// A distinct, decodable 8 x 8 PNG per garment id.
Uint8List photoFor(String id) {
  final seed = id.codeUnits.fold<int>(7, (a, b) => (a * 31 + b) & 0xffffff);
  final image = img.Image(width: 8, height: 8);
  img.fill(
    image,
    color: img.ColorRgb8(seed & 0xff, (seed >> 8) & 0xff, (seed >> 16) & 0xff),
  );
  return img.encodePng(image);
}

/// Deterministic fake of the on-device model. The visual "compatibility" of
/// an outfit is the mean pairwise dot product of its garment embeddings.
class FakeVisualRuntime implements VisualRuntime {
  FakeVisualRuntime({this.failEmbed = false, this.failScore = false, this.embedDelay});

  bool failEmbed;
  bool failScore;
  Duration? embedDelay;

  /// When set, every embed call waits for it, so a test controls exactly
  /// when embeddings become available.
  Completer<void>? gate;
  int embedCalls = 0;
  int embeddedImages = 0;
  int scoreCalls = 0;
  bool closed = false;

  @override
  Future<Float32List> embed(Float32List images, int count) async {
    embedCalls++;
    if (gate != null) await gate!.future;
    if (embedDelay != null) await Future<void>.delayed(embedDelay!);
    if (failEmbed) throw StateError('embed failed');
    embeddedImages += count;
    const dim = 512;
    const plane = 3 * 224 * 224;
    final out = Float32List(count * dim);
    for (var n = 0; n < count; n++) {
      // Depends on the pixels, so the same photo gives the same vector.
      var norm = 0.0;
      for (var d = 0; d < dim; d++) {
        final v = images[n * plane + (d * 293) % plane] + 0.01 * (d % 7);
        out[n * dim + d] = v;
        norm += v * v;
      }
      final scale = norm == 0 ? 1.0 : 1 / math.sqrt(norm);
      for (var d = 0; d < dim; d++) {
        out[n * dim + d] *= scale;
      }
    }
    return out;
  }

  @override
  Future<Float32List> score({
    required Float32List items,
    required Int64List slots,
    required List<bool> mask,
    required int batch,
    required int width,
    required int embeddingDim,
  }) async {
    scoreCalls++;
    if (failScore) throw StateError('score failed');
    final out = Float32List(batch);
    for (var b = 0; b < batch; b++) {
      var total = 0.0;
      var pairs = 0;
      for (var i = 0; i < width; i++) {
        if (!mask[b * width + i]) continue;
        for (var j = i + 1; j < width; j++) {
          if (!mask[b * width + j]) continue;
          var dot = 0.0;
          for (var d = 0; d < embeddingDim; d++) {
            dot +=
                items[(b * width + i) * embeddingDim + d] *
                items[(b * width + j) * embeddingDim + d];
          }
          total += dot;
          pairs++;
        }
      }
      out[b] = pairs == 0 ? 0 : 6 * total / pairs - 3;
    }
    return out;
  }

  @override
  Future<void> close() async => closed = true;
}
