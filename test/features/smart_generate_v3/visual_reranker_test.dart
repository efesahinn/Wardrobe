import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/domain/visual_reranker.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

import 'v3_test_support.dart';

OutfitRecommendation outfit(List<ClothingItem> items, int score) =>
    OutfitRecommendation(items, score, false);

void main() {
  const reranker = VisualReranker(logitMean: -1, logitStd: 2.5);

  test('maps categories to the head slots; accessories are not scored', () {
    expect(visualSlot(ClothingCategory.tops), 1);
    expect(visualSlot(ClothingCategory.bottoms), 2);
    expect(visualSlot(ClothingCategory.dresses), 3);
    expect(visualSlot(ClothingCategory.outerwear), 4);
    expect(visualSlot(ClothingCategory.shoes), 5);
    expect(visualSlot(ClothingCategory.accessories), isNull);
  });

  group('candidate pool', () {
    final tops = [for (var i = 0; i < 4; i++) garment('t$i', ClothingCategory.tops)];
    final bottoms = [for (var i = 0; i < 4; i++) garment('b$i', ClothingCategory.bottoms)];
    final shoes = [for (var i = 0; i < 10; i++) garment('s$i', ClothingCategory.shoes)];

    // v2 order where the same top + bottom fills the top of the ranking and
    // only the shoes change.
    List<OutfitRecommendation> ranked() {
      final list = <OutfitRecommendation>[];
      var score = 1000;
      for (final t in tops) {
        for (final b in bottoms) {
          for (final s in shoes) {
            list.add(outfit([t, b, s], score--));
          }
        }
      }
      return list;
    }

    test('caps near-duplicates that only differ by shoes or outerwear', () {
      const small = VisualReranker(logitMean: 0, logitStd: 1, maxCandidates: 16);
      final pool = small.pool(ranked());
      expect(pool, hasLength(16));
      final bases = <String, int>{};
      for (final o in pool) {
        final base = VisualReranker.baseKey(o);
        bases[base] = (bases[base] ?? 0) + 1;
      }
      expect(bases.values.every((n) => n <= small.maxPerBase), isTrue);
      expect(bases.length, greaterThanOrEqualTo(6));
    });

    test('caps how often one garment appears', () {
      const small = VisualReranker(
        logitMean: 0,
        logitStd: 1,
        maxCandidates: 30,
        maxPerGarment: 10,
      );
      final pool = small.pool(ranked());
      final perGarment = <String, int>{};
      for (final o in pool) {
        for (final item in o.items) {
          perGarment[item.id] = (perGarment[item.id] ?? 0) + 1;
        }
      }
      expect(pool, hasLength(30));
      expect(perGarment.values.every((n) => n <= 10), isTrue);
      expect(pool.map(VisualReranker.baseKey).toSet().length, 12);
    });

    test('keeps v2 order, takes only v2 candidates and never exceeds 160', () {
      final all = ranked();
      final pool = reranker.pool(all);
      expect(pool.length, lessThanOrEqualTo(160));
      final position = {for (var i = 0; i < all.length; i++) all[i]: i};
      for (var i = 1; i < pool.length; i++) {
        expect(position[pool[i]]!, greaterThan(position[pool[i - 1]]!));
      }
      expect(pool.every(all.contains), isTrue);
    });

    test('fills up when diversity caps leave too few candidates', () {
      final few = [
        for (var i = 0; i < 10; i++) outfit([tops[0], bottoms[0], shoes[i]], 100 - i),
      ];
      final pool = reranker.pool(few);
      expect(pool, hasLength(10));
      expect(pool, orderedEquals(few));
    });
  });

  group('combine', () {
    final a = [
      garment('t', ClothingCategory.tops),
      garment('b', ClothingCategory.bottoms),
      garment('s', ClothingCategory.shoes),
    ];
    final b = [
      garment('d', ClothingCategory.dresses),
      garment('s2', ClothingCategory.shoes),
    ];
    final c = [
      garment('t2', ClothingCategory.tops),
      garment('b2', ClothingCategory.bottoms),
      garment('s3', ClothingCategory.shoes),
    ];

    test('alpha 0 keeps v2 order and scores', () {
      const none = VisualReranker(logitMean: 0, logitStd: 1, alpha: 0);
      final pool = [outfit(a, 30), outfit(b, 20), outfit(c, 10)];
      final result = none.combine(pool, Float32List.fromList([-5, 0, 5]));
      expect(result.ranked.map((o) => o.score), [30, 20, 10]);
      expect(result.ranked.map((o) => o.items), [a, b, c]);
    });

    test('a strong visual signal reorders on v2 point scale', () {
      final pool = [outfit(a, 30), outfit(b, 29), outfit(c, 28)];
      final result = reranker.combine(pool, Float32List.fromList([-6, -1, 4]));
      expect(result.ranked.first.items, c);
      expect(result.ranked.last.items, a);
      // Same garments, same weather flag: only the order and score change.
      expect(
        result.ranked.map((o) => VisualReranker.outfitKey(o)).toSet(),
        pool.map(VisualReranker.outfitKey).toSet(),
      );
    });

    test('ties are broken deterministically', () {
      final pool = [outfit(c, 10), outfit(a, 10)];
      final first = reranker.combine(pool, Float32List.fromList([0, 0]));
      final second = reranker.combine(
        pool.reversed.toList(),
        Float32List.fromList([0, 0]),
      );
      expect(
        first.ranked.map(VisualReranker.outfitKey),
        second.ranked.map(VisualReranker.outfitKey),
      );
    });
  });

  group('inputs', () {
    final top = garment('t', ClothingCategory.tops);
    final bottom = garment('b', ClothingCategory.bottoms);
    final shoes = garment('s', ClothingCategory.shoes);
    final bag = garment('bag', ClothingCategory.accessories);
    final dress = garment('d', ClothingCategory.dresses);
    Float32List vector(double v) => Float32List(4)..fillRange(0, 4, v);

    test('pads outfits, skips accessories and sets slots and mask', () {
      final inputs = reranker.inputs(
        [
          outfit([top, bottom, shoes, bag], 1),
          outfit([dress, shoes], 1),
        ],
        {'t': vector(1), 'b': vector(2), 's': vector(3), 'd': vector(4)},
        4,
      )!;
      expect(inputs.width, 3);
      expect(inputs.slots, [1, 2, 5, 3, 5, 0]);
      expect(inputs.mask, [true, true, true, true, true, false]);
      expect(inputs.items.sublist(12, 16), everyElement(4.0));
      expect(inputs.items.sublist(20), everyElement(0.0));
    });

    test('returns null when a scored garment has no embedding', () {
      expect(
        reranker.inputs([outfit([top, bottom, shoes], 1)], {'t': vector(1)}, 4),
        isNull,
      );
    });
  });
}
