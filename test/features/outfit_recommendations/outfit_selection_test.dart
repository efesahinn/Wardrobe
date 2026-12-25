import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_selection.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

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
    'Regenerate changes every category when a strong alternative exists',
    () {
      final first = OutfitRecommendation(
        [
          garment('top-a', ClothingCategory.tops),
          garment('bottom-a', ClothingCategory.bottoms),
          garment('shoes-a', ClothingCategory.shoes),
          garment('coat-a', ClothingCategory.outerwear),
        ],
        100,
        true,
      );
      final sameCoat = OutfitRecommendation(
        [
          garment('top-b', ClothingCategory.tops),
          garment('bottom-b', ClothingCategory.bottoms),
          garment('shoes-b', ClothingCategory.shoes),
          first.items.last,
        ],
        99,
        true,
      );
      final fresh = OutfitRecommendation(
        [
          sameCoat.items[0],
          sameCoat.items[1],
          sameCoat.items[2],
          garment('coat-b', ClothingCategory.outerwear),
        ],
        94,
        true,
      );
      expect(nextOutfit([first, sameCoat, fresh], []), first);
      expect(nextOutfit([first, sameCoat, fresh], [first]), fresh);
    },
  );

  test('Regenerate does not promote a very weak unseen outfit', () {
    final strong = OutfitRecommendation(
      [
        garment('top-a', ClothingCategory.tops),
        garment('bottom-a', ClothingCategory.bottoms),
        garment('shoes-a', ClothingCategory.shoes),
      ],
      100,
      true,
    );
    final weak = OutfitRecommendation(
      [
        garment('top-b', ClothingCategory.tops),
        garment('bottom-b', ClothingCategory.bottoms),
        garment('shoes-b', ClothingCategory.shoes),
      ],
      40,
      true,
    );
    expect(nextOutfit([strong, weak], [strong]), isNull);
  });

  test(
    'cool or wet weather excludes open shoes; warm dry weather permits them',
    () {
      final shoes = [
        garment(
          'Tan Leather Slides',
          ClothingCategory.shoes,
          subcategory: 'Slides',
        ),
        garment(
          'Chocolate Leather Sandals',
          ClothingCategory.shoes,
          subcategory: 'Sandals',
        ),
        garment(
          'White Sneakers',
          ClothingCategory.shoes,
          subcategory: 'Sneakers',
        ),
      ];
      for (final degrees in [14.0, 15.0, 19.0]) {
        expect(
          eligibleForOutfit(
            shoes,
            OutfitOccasion.casual,
            degrees,
          ).map((item) => item.id),
          ['White Sneakers'],
        );
      }
      const rain = CurrentWeather(
        city: WeatherCity.izmir,
        temperatureC: 26,
        apparentTemperatureC: 26,
        precipitationMm: 2,
        weatherCode: 61,
      );
      expect(
        eligibleForOutfit(
          shoes,
          OutfitOccasion.casual,
          26,
          ClothingSeason.summer,
          rain,
        ).map((item) => item.id),
        ['White Sneakers'],
      );
      expect(eligibleForOutfit(shoes, OutfitOccasion.casual, 26), hasLength(3));
    },
  );

  test('cold weather removes clearly summer linen pieces', () {
    final pieces = [
      ClothingItem(
        id: 'linen',
        name: 'Beige Linen Trousers',
        category: ClothingCategory.bottoms,
        color: 'Beige',
        season: ClothingSeason.summer,
      ),
      garment('Jeans', ClothingCategory.bottoms),
    ];
    expect(
      eligibleForOutfit(
        pieces,
        OutfitOccasion.casual,
        8,
      ).map((item) => item.id),
      ['Jeans'],
    );
  });

  test('candidate pool includes multiple suitable coats', () {
    final wardrobe = [
      garment('top', ClothingCategory.tops),
      garment('bottom', ClothingCategory.bottoms),
      garment('shoes', ClothingCategory.shoes),
      garment('coat-a', ClothingCategory.outerwear),
      garment('coat-b', ClothingCategory.outerwear),
    ];
    const cool = CurrentWeather(
      city: WeatherCity.izmir,
      temperatureC: 14,
      apparentTemperatureC: 14,
      precipitationMm: 0,
      weatherCode: 3,
    );
    List<OutfitRecommendation> candidates = [];
    const OutfitEngine().recommend(
      wardrobe: wardrobe,
      occasion: OutfitOccasion.casual,
      season: ClothingSeason.autumn,
      weather: cool,
      onRankedCandidates: (ranked) => candidates = ranked,
    );
    expect(candidates.map((outfit) => outfit.items.last.id).toSet(), {
      'coat-a',
      'coat-b',
    });
  });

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
