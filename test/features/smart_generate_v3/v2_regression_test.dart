import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/domain/visual_reranker.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

import 'v3_test_support.dart';

// Smart Generate v3 adds two read-only entry points to OutfitEngine:
// `onRankedCandidates` and `diversify`. These tests pin that v2 output is
// unchanged by them, i.e. with v3 disabled the app gets exactly v2.

List<String> _signature(List<OutfitRecommendation> outfits) => [
  for (final o in outfits)
    '${VisualReranker.outfitKey(o)}#${o.score}#${o.weatherConsidered}',
];

const _weathers = <CurrentWeather?>[
  null,
  CurrentWeather(
    city: WeatherCity.izmir,
    temperatureC: 6,
    apparentTemperatureC: 3,
    precipitationMm: 2,
    weatherCode: 61,
  ),
  CurrentWeather(
    city: WeatherCity.izmir,
    temperatureC: 31,
    apparentTemperatureC: 33,
    precipitationMm: 0,
    weatherCode: 0,
  ),
];

List<List<ClothingItem>> _wardrobes() => [
  sampleWardrobe(),
  [
    garment('top', ClothingCategory.tops, style: 'Casual'),
    garment('bottom', ClothingCategory.bottoms),
    garment('shoes', ClothingCategory.shoes),
  ],
  [
    garment('dress', ClothingCategory.dresses, season: ClothingSeason.summer),
    garment('heels', ClothingCategory.shoes, style: 'Formal'),
    garment('blazer', ClothingCategory.outerwear, style: 'Business'),
  ],
  [garment('lonely-top', ClothingCategory.tops)],
  const [],
];

void main() {
  const engine = OutfitEngine();

  test('the candidate hook does not change v2 results', () {
    for (final wardrobe in _wardrobes()) {
      for (final occasion in OutfitOccasion.values) {
        for (final season in ClothingSeason.values) {
          for (final weather in _weathers) {
            final plain = engine.recommend(
              wardrobe: wardrobe,
              occasion: occasion,
              season: season,
              weather: weather,
            );
            List<OutfitRecommendation>? seen;
            final hooked = engine.recommend(
              wardrobe: wardrobe,
              occasion: occasion,
              season: season,
              weather: weather,
              onRankedCandidates: (ranked) => seen = ranked,
            );
            expect(_signature(hooked), _signature(plain));
            // No candidates (no shoes, no top + bottom or dress): v2 returns
            // early and the hook is not called.
            final candidates = seen ?? const <OutfitRecommendation>[];
            if (candidates.isEmpty) expect(plain, isEmpty);
            // v2's own diversity step on the hooked candidates gives v2.
            expect(_signature(engine.diversify(candidates)), _signature(plain));
          }
        }
      }
    }
  });

  test('candidates are read-only and ranked best first', () {
    List<OutfitRecommendation>? seen;
    engine.recommend(
      wardrobe: sampleWardrobe(),
      occasion: OutfitOccasion.casual,
      season: ClothingSeason.winter,
      onRankedCandidates: (ranked) => seen = ranked,
    );
    expect(seen, isNotEmpty);
    for (var i = 1; i < seen!.length; i++) {
      expect(seen![i - 1].score, greaterThanOrEqualTo(seen![i].score));
    }
    expect(() => seen!.removeLast(), throwsUnsupportedError);
  });

  test('preferred styles, which change v2 scoring, are unaffected too', () {
    for (final occasion in OutfitOccasion.values) {
      final plain = engine.recommend(
        wardrobe: sampleWardrobe(),
        occasion: occasion,
        season: ClothingSeason.spring,
        preferredStyles: {OutfitOccasion.business},
      );
      final hooked = engine.recommend(
        wardrobe: sampleWardrobe(),
        occasion: occasion,
        season: ClothingSeason.spring,
        preferredStyles: {OutfitOccasion.business},
        onRankedCandidates: (_) {},
      );
      expect(_signature(hooked), _signature(plain));
    }
  });
}
