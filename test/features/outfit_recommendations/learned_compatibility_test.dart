import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/asset_compatibility_loader.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/compatibility_scorer.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/learned_compatibility.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_selection.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';
import 'package:wardrobe_plus/features/weather/domain/weather_state.dart';

// Paths are relative to the package root, where `flutter test` runs.
Map<String, dynamic> readJson(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

String sourceText(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

class _TextBundle extends CachingAssetBundle {
  _TextBundle(this.text);
  final String text;

  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
}

class _OfflineWeather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async =>
      throw StateError('offline');

  @override
  Future<List<WeatherCity>> searchCities(String query) async => const [];
}

/// Mirrors the Outfits screen's month-to-season rule.
ClothingSeason currentSeason() {
  final month = DateTime.now().month;
  if (month >= 3 && month <= 5) return ClothingSeason.spring;
  if (month >= 6 && month <= 8) return ClothingSeason.summer;
  if (month >= 9 && month <= 11) return ClothingSeason.autumn;
  return ClothingSeason.winter;
}

ClothingItem piece(
  String id,
  ClothingCategory category, {
  required String color,
  String? subcategory,
  String? style,
}) => ClothingItem(
  id: id,
  name: id,
  category: category,
  color: color,
  season: ClothingSeason.allSeasons,
  subcategory: subcategory,
  style: style,
);

CompatibilityItem modelInput(ClothingItem item) => CompatibilityItem(
  category: item.category.name,
  color: item.color,
  style: item.style,
  subcategory: item.subcategory,
  name: item.name,
);

List<ClothingItem> demoWardrobe() {
  final text = File('assets/demo_wardrobe/demo_items.json')
      .readAsStringSync()
      .replaceFirst('﻿', '');
  return [
    for (final raw in jsonDecode(text) as List<dynamic>)
      ClothingItem(
        id: raw['id'] as String,
        name: raw['name'] as String,
        category: ClothingCategory.values.byName(raw['category'] as String),
        color: raw['color'] as String,
        subcategory: raw['subcategory'] as String,
        season: ClothingSeason.values.byName(
          (raw['season'] as String?) ?? 'allSeasons',
        ),
        style: raw['style'] as String?,
      ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final modelJson = readJson('assets/ml/model_v1.json');
  final learned = LearnedCompatibility.fromJson(modelJson);

  group('bundled model', () {
    test('asset and scorer are the reviewed ml/ outputs', () {
      expect(modelJson, readJson('ml/artifacts/model_v1.json'));
      expect(
        sourceText(
          'lib/features/outfit_recommendations/domain/compatibility_scorer.dart',
        ),
        sourceText('ml/dart_reference/lib/compatibility_scorer.dart'),
      );
      expect(learned.modelVersion, '1.0.0');
      expect(learned.weight, 16);
    });

    test('reproduces every Python parity example', () {
      final parity = readJson('ml/artifacts/parity_examples.json');
      expect(parity['model_version'], learned.modelVersion);
      final tolerance = (parity['tolerance'] as num).toDouble();
      final examples = parity['examples'] as List<dynamic>;
      expect(examples, hasLength(274));
      final order = learned.model.featureOrder;
      for (final raw in examples) {
        final example = raw as Map<String, dynamic>;
        final id = example['id'];
        final items = [
          for (final input in example['items'] as List<dynamic>)
            CompatibilityItem(
              category: input['category'] as String,
              color: input['color'] as String?,
              style: input['style'] as String?,
              subcategory: input['subcategory'] as String?,
              name: input['name'] as String?,
            ),
        ];
        final expected = example['expected'] as Map<String, dynamic>;
        final result = learned.model.score(items);
        if (expected.containsKey('error')) {
          expect(result, isNull, reason: '$id');
          continue;
        }
        expect(result, isNotNull, reason: '$id');
        expect(
          [for (final x in result!.items) x.toJson()],
          expected['normalized'],
          reason: '$id',
        );
        final features = expected['features'] as Map<String, dynamic>;
        for (var i = 0; i < order.length; i++) {
          expect(
            result.features[i],
            closeTo((features[order[i]] as num).toDouble(), tolerance),
            reason: '$id ${order[i]}',
          );
        }
        expect(
          result.logit,
          closeTo((expected['logit'] as num).toDouble(), tolerance),
          reason: '$id logit',
        );
        expect(
          result.score,
          closeTo((expected['score'] as num).toDouble(), tolerance),
          reason: '$id score',
        );
      }
    });

    test('rejects an unsupported schema', () {
      expect(
        () => LearnedCompatibility.fromJson({
          ...modelJson,
          'schema_version': 'wardrobe-compat/2',
        }),
        throwsFormatException,
      );
    });

    test('loader returns the model, or null instead of throwing', () async {
      expect((await loadLearnedCompatibility())?.modelVersion, '1.0.0');
      expect(
        await loadLearnedCompatibility(asset: 'assets/ml/missing.json'),
        isNull,
      );
      expect(
        await loadLearnedCompatibility(bundle: _TextBundle('not json')),
        isNull,
      );
      expect(
        await loadLearnedCompatibility(
          bundle: _TextBundle('{"schema_version": "wardrobe-compat/2"}'),
        ),
        isNull,
      );
    });
  });

  group('OutfitEngine with the learned model', () {
    const rules = OutfitEngine();
    final hybrid = OutfitEngine(compatibility: learned);

    test('replaces only the colour-pair rule', () {
      final wardrobe = [
        piece(
          'shirt',
          ClothingCategory.tops,
          color: 'White',
          subcategory: 'Shirt',
          style: 'Business',
        ),
        piece(
          'chinos',
          ClothingCategory.bottoms,
          color: 'Beige',
          subcategory: 'Chinos',
        ),
        piece(
          'loafers',
          ClothingCategory.shoes,
          color: 'Brown',
          subcategory: 'Loafers',
        ),
      ];
      // Summer without weather: no outerwear, a single candidate.
      final before = rules
          .recommend(
            wardrobe: wardrobe,
            occasion: OutfitOccasion.business,
            season: ClothingSeason.summer,
          )
          .single;
      final after = hybrid
          .recommend(
            wardrobe: wardrobe,
            occasion: OutfitOccasion.business,
            season: ClothingSeason.summer,
          )
          .single;
      final logit = learned.model.score(wardrobe.map(modelInput).toList())!;
      // White, beige and brown are neutral: three pairs worth 2 each.
      expect(after.score, before.score - 6 + (16 * logit.logit).round());
      expect(
        after.items.map((item) => item.id),
        before.items.map((item) => item.id),
      );
    });

    test('Quick Swap ranks replacements by the model', () {
      final shirt = piece(
        'shirt',
        ClothingCategory.tops,
        color: 'White',
        subcategory: 'Shirt',
      );
      final chinos = piece(
        'chinos',
        ClothingCategory.bottoms,
        color: 'Beige',
        subcategory: 'Chinos',
      );
      final shoes = [
        piece(
          'a-loafers',
          ClothingCategory.shoes,
          color: 'Brown',
          subcategory: 'Loafers',
        ),
        piece(
          'b-sneakers',
          ClothingCategory.shoes,
          color: 'White',
          subcategory: 'Sneakers',
        ),
        piece(
          'c-boots',
          ClothingCategory.shoes,
          color: 'Black',
          subcategory: 'Boots',
        ),
        piece(
          'd-heels',
          ClothingCategory.shoes,
          color: 'Pink',
          subcategory: 'Heels',
        ),
        piece(
          'e-sandals',
          ClothingCategory.shoes,
          color: 'Orange',
          subcategory: 'Sandals',
        ),
      ];
      final outfit = OutfitRecommendation(
        [shirt, chinos, shoes.first],
        0,
        false,
      );
      final alternatives = hybrid.rankAlternatives(
        outfit: outfit,
        selected: shoes.first,
        wardrobe: [shirt, chinos, ...shoes],
        occasion: OutfitOccasion.casual,
        season: ClothingSeason.summer,
      );
      int points(ClothingItem shoe) =>
          (16 *
                  learned.model
                      .score([shirt, chinos, shoe].map(modelInput).toList())!
                      .logit)
              .round();
      final expected = shoes.skip(1).toList()
        ..sort((a, b) {
          final difference = points(b).compareTo(points(a));
          return difference != 0 ? difference : a.id.compareTo(b.id);
        });
      expect(expected.map(points).toSet().length, greaterThan(1));
      expect(
        alternatives.map((alternative) => alternative.item.id),
        expected.map((shoe) => shoe.id),
      );
    });

    test('demo wardrobe stays complete, deterministic and top-3', () {
      final wardrobe = demoWardrobe();
      expect(wardrobe, hasLength(88));
      for (final occasion in OutfitOccasion.values) {
        for (final season in ClothingSeason.values) {
          final first = hybrid.recommend(
            wardrobe: wardrobe,
            occasion: occasion,
            season: season,
          );
          final again = hybrid.recommend(
            wardrobe: wardrobe.reversed.toList(),
            occasion: occasion,
            season: season,
          );
          expect(first, hasLength(3));
          expect(first.every((o) => isCompleteOutfit(o.items)), isTrue);
          expect(
            first.map((o) => o.items.map((item) => item.id).join('|')),
            again.map((o) => o.items.map((item) => item.id).join('|')),
            reason: '${occasion.name} ${season.name}',
          );
        }
      }
    });

    testWidgets('Smart Generate on the Outfits screen uses the model', (
      tester,
    ) async {
      final wardrobe = demoWardrobe();
      const occasion = OutfitOccasion.casual;
      final season = currentSeason();
      final eligible = eligibleForOutfit(wardrobe, occasion, null, season);
      List<String> top(OutfitEngine engine) {
        var pool = <OutfitRecommendation>[];
        engine.recommend(
          wardrobe: eligible,
          occasion: occasion,
          season: season,
          onRankedCandidates: (ranked) => pool = balancedCandidatePool(ranked),
        );
        final chosen = nextOutfit(pool, const []);
        expect(chosen, isNotNull);
        return chosen!.items.map((item) => item.id).toList();
      }

      final expected = top(hybrid);
      expect(expected, isNot(top(rules)));

      final weather = WeatherState(_OfflineWeather());
      addTearDown(weather.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OutfitsScreen(
              items: Future.value(wardrobe),
              weatherState: weather,
              compatibility: Future.value(learned),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Generate Outfits'));
      });

      for (var i = 0; i < 150; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(
            const Duration(milliseconds: 200),
          );
        });

        await tester.pump(const Duration(milliseconds: 100));

        if (find.text('Regenerate Outfit').evaluate().isNotEmpty) {
          break;
        }
      }

      expect(find.text('Regenerate Outfit'), findsOneWidget);
      final shown = find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> && key.value.startsWith('outfit-1-');
      });
      expect(
        shown.evaluate().map((element) => element.widget.key),
        unorderedEquals([for (final id in expected) ValueKey('outfit-1-$id')]),
      );
    });
  });
}
