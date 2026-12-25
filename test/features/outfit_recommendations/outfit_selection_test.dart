import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_selection.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

ClothingItem garment(
  String id,
  ClothingCategory category, {
  String? subcategory,
  String? style,
}) => ClothingItem(
  id: id,
  name: id,
  category: category,
  color: 'Black',
  season: ClothingSeason.allSeasons,
  subcategory: subcategory,
  style: style,
);

void main() {
  test(
    'regeneration never repeats an already shown outfit and favors new pieces',
    () {
      final topA = garment('top-a', ClothingCategory.tops);
      final topB = garment('top-b', ClothingCategory.tops);
      final topC = garment('top-c', ClothingCategory.tops);
      final pants = garment('pants', ClothingCategory.bottoms);
      final shoes = garment('shoes', ClothingCategory.shoes);
      final ranked = [
        OutfitRecommendation([topA, pants, shoes], 100, true),
        OutfitRecommendation([topB, pants, shoes], 99, true),
        OutfitRecommendation([topC, pants, shoes], 98, true),
      ];
      final recent = <OutfitRecommendation>[];
      for (var i = 0; i < ranked.length; i++) {
        final next = nextOutfit(ranked, recent);
        expect(next, isNotNull);
        expect(
          recent.map(outfitIdentity),
          isNot(contains(outfitIdentity(next!))),
        );
        recent.add(next);
      }
      expect(nextOutfit(ranked, recent), isNull);
    },
  );

  test('15 C excludes shorts but keeps suitable bottoms', () {
    final wardrobe = [
      garment(
        'Khaki Utility Shorts',
        ClothingCategory.bottoms,
        subcategory: 'Shorts',
      ),
      garment(
        'Black Trousers',
        ClothingCategory.bottoms,
        subcategory: 'Trousers',
      ),
    ];
    final eligible = eligibleForOutfit(wardrobe, OutfitOccasion.casual, 15);
    expect(eligible.map((item) => item.id), ['Black Trousers']);
    expect(
      eligibleForOutfit(wardrobe, OutfitOccasion.casual, 24),
      hasLength(2),
    );
    expect(
      eligibleForOutfit(
        wardrobe,
        OutfitOccasion.casual,
        null,
        ClothingSeason.winter,
      ).map((item) => item.id),
      ['Black Trousers'],
    );
  });

  test('Sport excludes structured clothing but keeps tees and leggings', () {
    final wardrobe = [
      garment(
        'White Dress Shirt',
        ClothingCategory.tops,
        subcategory: 'Shirt',
        style: 'Business',
      ),
      garment(
        'White T-Shirt',
        ClothingCategory.tops,
        subcategory: 'T-Shirt',
        style: 'Casual',
      ),
      garment(
        'Black Stretch Leggings',
        ClothingCategory.bottoms,
        subcategory: 'Leggings',
        style: 'Sport',
      ),
      garment(
        'Black Pleated Skirt',
        ClothingCategory.bottoms,
        subcategory: 'Skirt',
        style: 'Formal',
      ),
      garment(
        'White Sneakers',
        ClothingCategory.shoes,
        subcategory: 'Sneakers',
      ),
      garment('Black Heels', ClothingCategory.shoes, subcategory: 'Heels'),
    ];
    final eligible = eligibleForOutfit(wardrobe, OutfitOccasion.sport, 15);
    expect(eligible.map((item) => item.id), [
      'White T-Shirt',
      'Black Stretch Leggings',
      'White Sneakers',
    ]);
    final outfits = const OutfitEngine().recommend(
      wardrobe: eligible,
      occasion: OutfitOccasion.sport,
      season: ClothingSeason.autumn,
    );
    expect(outfits, isNotEmpty);
    expect(
      outfits.first.items.map((item) => item.id),
      containsAll([
        'White T-Shirt',
        'Black Stretch Leggings',
        'White Sneakers',
      ]),
    );
  });
}
