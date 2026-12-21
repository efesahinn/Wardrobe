import 'dart:convert';
import 'dart:io';

import 'package:wardrobe_plus/features/outfit_recommendations/domain/learned_compatibility.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

void main() {
  final catalog = jsonDecode(
    File('assets/demo_wardrobe/demo_items.json').readAsStringSync(),
  ) as List<dynamic>;
  final wardrobe = [
    for (final raw in catalog)
      ClothingItem(
        id: raw['id'] as String,
        name: raw['name'] as String,
        category: ClothingCategory.values.byName(raw['category'] as String),
        color: raw['color'] as String,
        subcategory: raw['subcategory'] as String,
        style: raw['style'] as String?,
        season: ClothingSeason.values.byName(
          (raw['season'] as String?) ?? 'allSeasons',
        ),
      ),
    for (var i = 0; i < 12; i++)
      ClothingItem(
        id: 'personal-sample-$i',
        name: 'Sample ${i + 1}',
        category: [
          ClothingCategory.tops,
          ClothingCategory.bottoms,
          ClothingCategory.shoes,
        ][i % 3],
        color: ['Black', 'Navy', 'Beige'][i % 3],
        season: ClothingSeason.allSeasons,
        style: 'Casual',
      ),
  ];
  final model = LearnedCompatibility.fromJson(
    jsonDecode(File('assets/ml/model_v1.json').readAsStringSync())
        as Map<String, dynamic>,
  );
  final engine = OutfitEngine(compatibility: model);
  const weather = CurrentWeather(
    city: WeatherCity.izmir,
    temperatureC: 10,
    apparentTemperatureC: 8,
    precipitationMm: 0,
    weatherCode: 3,
  );
  List<OutfitRecommendation> run() => engine.recommend(
    wardrobe: wardrobe,
    occasion: OutfitOccasion.casual,
    season: ClothingSeason.winter,
    weather: weather,
  );
  run(); // Warm-up is excluded from measurement.
  final durations = <int>[];
  for (var i = 0; i < 5; i++) {
    final watch = Stopwatch()..start();
    final result = run();
    watch.stop();
    if (result.isEmpty) throw StateError('No recommendations');
    durations.add(watch.elapsedMilliseconds);
  }
  durations.sort();
  stdout.writeln(
    'environment=${Platform.operatingSystem} '
    'items=${wardrobe.length} model=${model.modelVersion} '
    'runs_ms=$durations median_ms=${durations[2]}',
  );
}
