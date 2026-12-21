import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/learned_compatibility.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

void main() {
  final catalog =
      (jsonDecode(
            File('assets/demo_wardrobe/demo_items.json')
                .readAsStringSync()
                .replaceFirst('\uFEFF', ''),
          ) as List<dynamic>)
          .map(
            (raw) => ClothingItem(
              id: raw['id'] as String,
              name: raw['name'] as String,
              category: ClothingCategory.values.byName(
                raw['category'] as String,
              ),
              color: raw['color'] as String,
              subcategory: raw['subcategory'] as String?,
              style: raw['style'] as String?,
              season: ClothingSeason.values.byName(
                (raw['season'] as String?) ?? 'allSeasons',
              ),
            ),
          )
          .toList();
  final model = LearnedCompatibility.fromJson(
    jsonDecode(File('assets/ml/model_v1.json').readAsStringSync())
        as Map<String, dynamic>,
  );
  final engine = OutfitEngine(compatibility: model);
  ClothingItem item(int number) =>
      catalog.singleWhere((piece) => piece.id == 'demo_$number');
  const cold = CurrentWeather(
    city: WeatherCity.izmir,
    temperatureC: 8,
    apparentTemperatureC: 5,
    precipitationMm: 0,
    weatherCode: 3,
  );

  test('winter knitwear does not pair with linen shorts and a jacket', () {
    final outfits = engine.recommend(
      wardrobe: [item(35), item(32), item(13), item(56), item(77), item(62)],
      occasion: OutfitOccasion.casual,
      season: ClothingSeason.winter,
      weather: cold,
    );
    expect(outfits, isNotEmpty);
    expect(
      outfits.every(
        (outfit) => outfit.items.every((piece) => piece.id != 'demo_56'),
      ),
      isTrue,
    );
  });

  test('mild transitional weather still allows a sweatshirt and shorts', () {
    const mild = CurrentWeather(
      city: WeatherCity.izmir,
      temperatureC: 21,
      apparentTemperatureC: 21,
      precipitationMm: 0,
      weatherCode: 2,
    );
    final outfits = engine.recommend(
      wardrobe: [item(32), item(56), item(77)],
      occasion: OutfitOccasion.casual,
      season: ClothingSeason.spring,
      weather: mild,
    );
    expect(outfits, hasLength(1));
    expect(outfits.single.items.map((piece) => piece.id), [
      'demo_32',
      'demo_56',
      'demo_77',
    ]);
  });

  test('full demo wardrobe offers varied shoes and coats in cold weather', () {
    final outfits = engine.recommend(
      wardrobe: catalog,
      occasion: OutfitOccasion.casual,
      season: ClothingSeason.winter,
      weather: cold,
    );
    expect(outfits, hasLength(3));
    expect(outfits.every((o) => isCompleteOutfit(o.items)), isTrue);
    expect(
      outfits.every(
        (o) => o.items.every(
          (piece) =>
              piece.id != 'demo_56' ||
              !o.items.any((other) => other.id == 'demo_35'),
        ),
      ),
      isTrue,
    );
    final shoes = outfits
        .map(
          (o) => o.items
              .singleWhere((piece) => piece.category == ClothingCategory.shoes)
              .id,
        )
        .toSet();
    final coats = outfits
        .map(
          (o) => o.items
              .singleWhere(
                (piece) => piece.category == ClothingCategory.outerwear,
              )
              .id,
        )
        .toSet();
    expect(shoes.length, greaterThan(1));
    expect(coats.length, greaterThan(1));
  });

  test('business ranks dress shirt above hoodie in Quick Swap', () {
    final current = OutfitRecommendation(
      [item(21), item(48), item(80)],
      0,
      false,
    );
    final alternatives = engine.rankAlternatives(
      outfit: current,
      selected: item(21),
      wardrobe: [item(21), item(42), item(30), item(48), item(80)],
      occasion: OutfitOccasion.business,
      season: ClothingSeason.autumn,
    );
    expect(alternatives.map((a) => a.item.id), ['demo_42', 'demo_30']);
    expect(alternatives.first.outfit.items.map((piece) => piece.id), [
      'demo_42',
      'demo_48',
      'demo_80',
    ]);
  });

  test('business outfits prefer appropriate shoes to running shoes', () {
    final outfits = engine.recommend(
      wardrobe: [
        item(21),
        item(42),
        item(30),
        item(48),
        item(51),
        item(78),
        item(80),
        item(84),
      ],
      occasion: OutfitOccasion.business,
      season: ClothingSeason.autumn,
    );
    expect(outfits, hasLength(3));
    expect(
      outfits.every(
        (o) => o.items.every(
          (piece) => piece.id != 'demo_78' && piece.id != 'demo_30',
        ),
      ),
      isTrue,
    );
  });

  test('full business catalog varies garments without athletic footwear', () {
    final outfits = engine.recommend(
      wardrobe: catalog,
      occasion: OutfitOccasion.business,
      season: ClothingSeason.winter,
      weather: cold,
    );
    expect(outfits, hasLength(3));
    expect(
      outfits.every(
        (outfit) => outfit.items.every(
          (piece) => !['demo_78', 'demo_79'].contains(piece.id),
        ),
      ),
      isTrue,
    );
    expect(
      outfits.map((outfit) => outfit.items.first.id).toSet().length,
      greaterThan(1),
    );
    expect(
      outfits.map((outfit) => outfit.items.last.id).toSet().length,
      greaterThan(1),
    );
  });

  test('diverse strong catalog choices avoid identical beige palettes', () {
    final outfits = engine.recommend(
      wardrobe: [
        item(35),
        item(32),
        item(21),
        item(13),
        item(43),
        item(48),
        item(77),
        item(76),
        item(80),
        item(62),
        item(72),
      ],
      occasion: OutfitOccasion.casual,
      season: ClothingSeason.autumn,
    );
    expect(outfits, hasLength(3));
    final palettes = outfits.map(
      (o) =>
          o.items.map((piece) => piece.color.toLowerCase()).toSet().join('|'),
    );
    expect(palettes.toSet().length, greaterThan(1));
    expect(
      outfits
          .map((o) => o.items.map((piece) => piece.id).toSet())
          .any((ids) => !ids.contains('demo_77')),
      isTrue,
    );
  });
}
