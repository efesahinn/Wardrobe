import 'dart:math' as math;
import 'dart:typed_data';

import '../../outfit_recommendations/domain/outfit_engine.dart';
import '../../wardrobe/domain/clothing_item.dart';

/// On-device model runtime (ONNX Runtime in the app, fakes in tests).
abstract class VisualRuntime {
  /// [images]: float32 NCHW data for [count] images of 3 x 224 x 224.
  /// Returns count x embeddingDim floats, L2-normalized.
  Future<Float32List> embed(Float32List images, int count);

  /// Scores [batch] outfits of up to [width] garments.
  Future<Float32List> score({
    required Float32List items,
    required Int64List slots,
    required List<bool> mask,
    required int batch,
    required int width,
    required int embeddingDim,
  });

  Future<void> close();
}

/// Slot ids of the head: 1 tops, 2 bottoms, 3 dresses, 4 outerwear,
/// 5 shoes; accessories are not scored (same as Smart Generate v2).
int? visualSlot(ClothingCategory category) => switch (category) {
  ClothingCategory.tops => 1,
  ClothingCategory.bottoms => 2,
  ClothingCategory.dresses => 3,
  ClothingCategory.outerwear => 4,
  ClothingCategory.shoes => 5,
  ClothingCategory.accessories => null,
};

class VisualScoringResult {
  const VisualScoringResult(this.ranked, this.visualLogits);

  /// v2 candidates in the new order, with scores on v2's point scale.
  final List<OutfitRecommendation> ranked;
  final Map<String, double> visualLogits;
}

/// Pure re-ranking logic: v2 decides which outfits are valid; v3 only
/// changes their order. The combined score keeps v2's point scale, so v2's
/// own quality window and diversity step stay meaningful:
///
///     combined = v2 + (alpha / (1 - alpha)) * std(v2) * z(visual)
///
/// which orders candidates exactly like
/// `alpha * z(visual) + (1 - alpha) * z(v2)`.
class VisualReranker {
  const VisualReranker({
    required this.logitMean,
    required this.logitStd,
    this.alpha = 0.5,
    this.maxCandidates = 160,
    this.maxPerGarment = 24,
    this.maxPerBase = 3,
  }) : assert(alpha >= 0 && alpha < 1);

  final double logitMean;
  final double logitStd;
  final double alpha;
  final int maxCandidates;

  /// Pool diversity: a garment may appear in at most [maxPerGarment] pool
  /// candidates, and one top + bottom (or one dress) in at most
  /// [maxPerBase], so the pool is not filled with near-duplicates that only
  /// differ by shoes or outerwear.
  final int maxPerGarment;
  final int maxPerBase;

  static String outfitKey(OutfitRecommendation outfit) =>
      (outfit.items.map((item) => item.id).toList()..sort()).join('|');

  static String baseKey(OutfitRecommendation outfit) =>
      (outfit.items
              .where(
                (item) =>
                    item.category != ClothingCategory.shoes &&
                    item.category != ClothingCategory.outerwear,
              )
              .map((item) => item.id)
              .toList()
            ..sort())
          .join('|');

  /// The candidates to score, taken from v2's ranking in v2 order. Pass 1
  /// enforces the diversity caps; if that yields fewer than
  /// [maxCandidates], pass 2 fills up in v2 order. Every candidate is one v2
  /// already produced, so hard constraints are untouched.
  List<OutfitRecommendation> pool(List<OutfitRecommendation> v2Ranked) {
    final selected = <OutfitRecommendation>[];
    final chosen = <String>{};
    final perGarment = <String, int>{};
    final perBase = <String, int>{};
    for (final outfit in v2Ranked) {
      if (selected.length == maxCandidates) break;
      final base = baseKey(outfit);
      if ((perBase[base] ?? 0) >= maxPerBase) continue;
      if (outfit.items.any((i) => (perGarment[i.id] ?? 0) >= maxPerGarment)) {
        continue;
      }
      selected.add(outfit);
      chosen.add(outfitKey(outfit));
      perBase[base] = (perBase[base] ?? 0) + 1;
      for (final item in outfit.items) {
        perGarment[item.id] = (perGarment[item.id] ?? 0) + 1;
      }
    }
    for (final outfit in v2Ranked) {
      if (selected.length == maxCandidates) break;
      if (chosen.add(outfitKey(outfit))) selected.add(outfit);
    }
    // Keep v2's order inside the pool.
    final rank = {for (var i = 0; i < v2Ranked.length; i++) outfitKey(v2Ranked[i]): i};
    selected.sort((a, b) => rank[outfitKey(a)]!.compareTo(rank[outfitKey(b)]!));
    return selected;
  }

  /// Builds the head inputs for [outfits]; null if any scored garment has no
  /// embedding (the caller then stays on v2 for the whole request).
  ({Float32List items, Int64List slots, List<bool> mask, int width})? inputs(
    List<OutfitRecommendation> outfits,
    Map<String, Float32List> embeddings,
    int embeddingDim,
  ) {
    var width = 2;
    for (final outfit in outfits) {
      final n = outfit.items.where((i) => visualSlot(i.category) != null).length;
      if (n > width) width = n;
    }
    final items = Float32List(outfits.length * width * embeddingDim);
    final slots = Int64List(outfits.length * width);
    final mask = List<bool>.filled(outfits.length * width, false);
    for (var b = 0; b < outfits.length; b++) {
      var k = 0;
      for (final item in outfits[b].items) {
        final slot = visualSlot(item.category);
        if (slot == null) continue;
        final vector = embeddings[item.id];
        if (vector == null || vector.length != embeddingDim) return null;
        items.setRange(
          (b * width + k) * embeddingDim,
          (b * width + k + 1) * embeddingDim,
          vector,
        );
        slots[b * width + k] = slot;
        mask[b * width + k] = true;
        k++;
      }
      if (k < 2) return null;
    }
    return (items: items, slots: slots, mask: mask, width: width);
  }

  VisualScoringResult combine(
    List<OutfitRecommendation> pool,
    Float32List logits,
  ) {
    if (pool.isEmpty) return const VisualScoringResult([], {});
    final v2 = pool.map((o) => o.score.toDouble()).toList();
    final mean = v2.reduce((a, b) => a + b) / v2.length;
    var variance = 0.0;
    for (final s in v2) {
      variance += (s - mean) * (s - mean);
    }
    var sd = math.sqrt(variance / v2.length);
    if (sd < 1) sd = 1; // identical v2 scores: one v2 point per z unit
    final weight = alpha / (1 - alpha) * sd;
    final rescored = <OutfitRecommendation>[];
    final logitsByKey = <String, double>{};
    for (var i = 0; i < pool.length; i++) {
      final z = (logits[i] - logitMean) / logitStd;
      final combined = (pool[i].score + weight * z).round();
      rescored.add(
        OutfitRecommendation(pool[i].items, combined, pool[i].weatherConsidered),
      );
      logitsByKey[outfitKey(pool[i])] = logits[i];
    }
    final order = List<int>.generate(rescored.length, (i) => i)
      ..sort((a, b) {
        final difference = rescored[b].score.compareTo(rescored[a].score);
        if (difference != 0) return difference;
        return outfitKey(rescored[a]).compareTo(outfitKey(rescored[b]));
      });
    return VisualScoringResult([
      for (final i in order) rescored[i],
    ], logitsByKey);
  }
}
