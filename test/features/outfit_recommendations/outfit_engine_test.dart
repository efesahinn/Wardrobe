import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

ClothingItem item(
  String id,
  ClothingCategory category, {
  String color = 'Black',
  ClothingSeason season = ClothingSeason.winter,
  String? style,
}) => ClothingItem(
  id: id,
  name: id,
  category: category,
  color: color,
  season: season,
  style: style,
);

void main() {
  const engine = OutfitEngine();
  const cold = CurrentWeather(
    city: WeatherCity.izmir,
    temperatureC: 8,
    apparentTemperatureC: 5,
    precipitationMm: 1,
    weatherCode: 61,
  );

  test('requires a complete outfit and uses only wardrobe items', () {
    expect(
      engine.recommend(
        wardrobe: [item('top', ClothingCategory.tops)],
        occasion: OutfitOccasion.casual,
        season: ClothingSeason.winter,
      ),
      isEmpty,
    );
    final wardrobe = [
      item('dress', ClothingCategory.dresses),
      item('shoe', ClothingCategory.shoes),
    ];
    final results = engine.recommend(
      wardrobe: wardrobe,
      occasion: OutfitOccasion.formal,
      season: ClothingSeason.winter,
    );
    expect(results, hasLength(1));
    expect(results.single.items.map((piece) => piece.id), ['dress', 'shoe']);
    expect(results.single.weatherConsidered, isFalse);
  });

  test('ranks distinct outfits by style, season, color and weather', () {
    final wardrobe = [
      item('casual-top', ClothingCategory.tops, style: 'Casual'),
      item(
        'formal-top',
        ClothingCategory.tops,
        color: 'Red',
        season: ClothingSeason.summer,
        style: 'Formal',
      ),
      item('bottom', ClothingCategory.bottoms, style: 'Casual'),
      item('shoe-a', ClothingCategory.shoes, style: 'Casual'),
      item('shoe-b', ClothingCategory.shoes, color: 'Blue'),
      item('coat', ClothingCategory.outerwear, style: 'Casual'),
    ];
    final results = engine.recommend(
      wardrobe: wardrobe,
      occasion: OutfitOccasion.casual,
      season: ClothingSeason.winter,
      weather: cold,
    );
    // Only two cold-weather Casual combinations meet the quality band.
    expect(results, hasLength(2));
    expect(
      results.first.items.map((piece) => piece.id),
      containsAll(['casual-top', 'bottom', 'shoe-a', 'coat']),
    );
    expect(results.every((result) => result.weatherConsidered), isTrue);
    expect(
      results
          .map((result) => result.items.map((item) => item.id).join(','))
          .toSet(),
      hasLength(2),
    );
    expect(results[0].score, greaterThanOrEqualTo(results[1].score));
    expect(
      results.every((result) => result.items.first.id != 'formal-top'),
      isTrue,
    );
  });

  test('warm weather omits outerwear and missing weather still recommends', () {
    final wardrobe = [
      item('top', ClothingCategory.tops),
      item('bottom', ClothingCategory.bottoms),
      item('shoes', ClothingCategory.shoes),
      item('coat', ClothingCategory.outerwear),
    ];
    const warm = CurrentWeather(
      city: WeatherCity.izmir,
      temperatureC: 30,
      apparentTemperatureC: 32,
      precipitationMm: 0,
      weatherCode: 0,
    );
    final warmResult = engine
        .recommend(
          wardrobe: wardrobe,
          occasion: OutfitOccasion.sport,
          season: ClothingSeason.summer,
          weather: warm,
        )
        .single;
    expect(warmResult.items.map((piece) => piece.id), isNot(contains('coat')));
    final offline = engine
        .recommend(
          wardrobe: wardrobe,
          occasion: OutfitOccasion.business,
          season: ClothingSeason.summer,
        )
        .single;
    expect(offline.weatherConsidered, isFalse);
  });

  test('Business and Casual prefer their own styled tops', () {
    final wardrobe = [
      item('casual', ClothingCategory.tops, style: 'Casual'),
      item('business', ClothingCategory.tops, style: 'Business'),
      item('bottom', ClothingCategory.bottoms),
      item('shoes', ClothingCategory.shoes),
    ];
    final casual = engine
        .recommend(
          wardrobe: wardrobe,
          occasion: OutfitOccasion.casual,
          season: ClothingSeason.winter,
        )
        .first;
    final business = engine
        .recommend(
          wardrobe: wardrobe,
          occasion: OutfitOccasion.business,
          season: ClothingSeason.winter,
        )
        .first;
    expect(casual.items.first.id, 'casual');
    expect(business.items.first.id, 'business');
  });

  test('reranking reduces overlap among strong rule-only alternatives', () {
    final wardrobe = [
      item('top-a', ClothingCategory.tops, style: 'Casual'),
      item('top-b', ClothingCategory.tops, style: 'Casual'),
      item('bottom-a', ClothingCategory.bottoms, style: 'Casual'),
      item('bottom-b', ClothingCategory.bottoms, style: 'Casual'),
      item('shoe-a', ClothingCategory.shoes, style: 'Casual'),
      item('shoe-b', ClothingCategory.shoes, style: 'Casual'),
      item(
        'bad-top',
        ClothingCategory.tops,
        style: 'Formal',
        season: ClothingSeason.summer,
      ),
    ];
    List<OutfitRecommendation> recommend(List<ClothingItem> input) =>
        engine.recommend(
          wardrobe: input,
          occasion: OutfitOccasion.casual,
          season: ClothingSeason.winter,
        );
    final results = recommend(wardrobe);
    expect(results, hasLength(3));
    expect(results.every((outfit) => isCompleteOutfit(outfit.items)), isTrue);
    expect(
      results.every(
        (outfit) => outfit.items.every((piece) => piece.id != 'bad-top'),
      ),
      isTrue,
    );
    expect(
      results
          .map(
            (outfit) => (outfit.items.map((piece) => piece.id).toList()..sort())
                .join('|'),
          )
          .toSet(),
      hasLength(3),
    );
    final firstIds = results.first.items.map((piece) => piece.id).toSet();
    final secondIds = results[1].items.map((piece) => piece.id).toSet();
    expect(firstIds.intersection(secondIds).length, lessThan(2));
    expect(
      recommend(wardrobe.reversed.toList())
          .map((outfit) => outfit.items.map((piece) => piece.id).toList()),
      results.map((outfit) => outfit.items.map((piece) => piece.id).toList()),
    );
  });

  test(
    'swap ranks owned same-category alternatives and preserves other pieces',
    () {
      final top = item('top', ClothingCategory.tops, style: 'Casual');
      final casual = item('casual', ClothingCategory.tops, style: 'Casual');
      final business = item(
        'business',
        ClothingCategory.tops,
        style: 'Business',
      );
      final bottom = item('bottom', ClothingCategory.bottoms);
      final shoes = item('shoes', ClothingCategory.shoes);
      final wardrobe = [top, casual, business, bottom, shoes];
      final original = engine
          .recommend(
            wardrobe: [top, bottom, shoes],
            occasion: OutfitOccasion.casual,
            season: ClothingSeason.winter,
          )
          .single;
      final options = engine.rankAlternatives(
        outfit: original,
        selected: top,
        wardrobe: wardrobe,
        occasion: OutfitOccasion.casual,
        season: ClothingSeason.winter,
      );
      expect(options.map((option) => option.item.id), ['casual', 'business']);
      expect(options.first.outfit.items.map((piece) => piece.id), [
        'casual',
        'bottom',
        'shoes',
      ]);
      expect(options.first.outfit.score, original.score);
      expect(
        options.every((option) => isCompleteOutfit(option.outfit.items)),
        isTrue,
      );
      expect(
        engine.rankAlternatives(
          outfit: original,
          selected: bottom,
          wardrobe: wardrobe,
          occasion: OutfitOccasion.casual,
          season: ClothingSeason.winter,
        ),
        isEmpty,
      );
    },
  );
}
