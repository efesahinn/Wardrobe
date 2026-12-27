import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/in_memory_outfit_journal.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_selection.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/stylist_service.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import 'package:wardrobe_plus/features/profile/domain/profile_preferences.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/embedding_cache.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/smart_generate_v3.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/screens/wardrobe_screen.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

import 'v3_test_support.dart';

List<Map<String, dynamic>> _catalog() => (jsonDecode(
  File('assets/demo_wardrobe_women/demo_items.json').readAsStringSync(),
) as List<dynamic>).cast<Map<String, dynamic>>();

List<ClothingItem> _catalogItems(List<Map<String, dynamic>> catalog) => [
  for (final raw in catalog)
    ClothingItem(
      id: raw['id'] as String,
      sourceId: 'demo:${raw['id']}',
      name: raw['name'] as String,
      category: ClothingCategory.values.byName(raw['category'] as String),
      color: raw['color'] as String,
      subcategory: raw['subcategory'] as String,
      style: raw['style'] as String,
      season: ClothingSeason.values.byName(raw['season'] as String),
    ),
];

class _ProfileStore implements ProfileStore {
  @override
  Future<ProfilePreferences> load() async => const ProfilePreferences();

  @override
  Future<void> save(ProfilePreferences preferences) async {}
}

class _Weather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async => CurrentWeather(
    city: city,
    temperatureC: 20,
    apparentTemperatureC: 20,
    precipitationMm: 0,
    weatherCode: 0,
  );

  @override
  Future<List<WeatherCity>> searchCities(String query) async => const [];
}

class _RecordingStylist implements StylistService {
  List<ClothingItem>? receivedWardrobe;

  @override
  bool get isAvailable => true;

  @override
  Future<List<StylistOutfit>> recommend({
    required String prompt,
    required List<ClothingItem> wardrobe,
    CurrentWeather? weather,
  }) async {
    receivedWardrobe = wardrobe;
    return [StylistOutfit(wardrobe, 'Demo outfit from the selected items.')];
  }
}

void main() {
  setUpAll(sqfliteFfiInit);
  test('15 C women catalog avoids shorts and keeps all occasions viable', () {
    final wardrobe = _catalogItems(_catalog());
    const weather = CurrentWeather(
      city: WeatherCity.izmir,
      temperatureC: 15,
      apparentTemperatureC: 15,
      precipitationMm: 0,
      weatherCode: 3,
    );
    for (final occasion in OutfitOccasion.values) {
      final eligible = eligibleForOutfit(
        wardrobe,
        occasion,
        weather.temperatureC,
        ClothingSeason.autumn,
      );
      final results = const OutfitEngine().recommend(
        wardrobe: eligible,
        occasion: occasion,
        season: ClothingSeason.autumn,
        weather: weather,
      );
      expect(results, isNotEmpty, reason: occasion.name);
      for (final outfit in results) {
        expect(
          outfit.items.any(
            (item) => item.subcategory?.toLowerCase() == 'shorts',
          ),
          isFalse,
        );
        expect(
          outfit.items.every(
            (item) => item.sourceId!.startsWith('demo:women_'),
          ),
          isTrue,
        );
      }
    }
  });
  test('100 women catalog items make complete outfits in all occasions', () {
    final wardrobe = _catalogItems(_catalog());
    expect(wardrobe, hasLength(100));
    for (final occasion in OutfitOccasion.values) {
      final results = const OutfitEngine().recommend(
        wardrobe: wardrobe,
        occasion: occasion,
        season: ClothingSeason.spring,
      );
      expect(results, isNotEmpty, reason: occasion.name);
      expect(results.length, lessThanOrEqualTo(3));
      for (final outfit in results) {
        expect(isCompleteOutfit(outfit.items), isTrue);
        expect(
          outfit.items.every(
            (item) => item.sourceId?.startsWith('demo:women_') == true,
          ),
          isTrue,
        );
      }
    }
  });

  test(
    'v3 ranks actual catalog images using only selected women items',
    () async {
      final catalog = _catalog();
      final women = _catalogItems(catalog);
      const man = ClothingItem(
        id: 'man',
        sourceId: 'demo:demo_01',
        name: 'Men top',
        category: ClothingCategory.tops,
        color: 'Black',
        season: ClothingSeason.allSeasons,
      );
      final selected = [man, ...women]
          .where((item) => item.sourceId?.startsWith('demo:women_') == true)
          .toList();
      expect(selected, hasLength(100));
      final images = {
        for (final entry in catalog)
          entry['id'] as String: entry['image'] as String,
      };
      final directory = await Directory.systemTemp.createTemp('women-v3-test-');
      final v3 = SmartGenerateV3(
        cache: EmbeddingCache(
          databaseFactory: databaseFactoryFfi,
          path: '${directory.path}${Platform.pathSeparator}embeddings.sqlite',
        ),
        manifestLoader: () async => committedManifest(),
        runtimeOpener: (_) async => FakeVisualRuntime(),
        imageReader: (item) async =>
            File('assets/demo_wardrobe_women/${images[item.id]}').readAsBytes(),
        timeBudget: const Duration(seconds: 30),
      );
      try {
        const engine = OutfitEngine();
        List<OutfitRecommendation>? candidates;
        final v2 = engine.recommend(
          wardrobe: selected,
          occasion: OutfitOccasion.casual,
          season: ClothingSeason.spring,
          onRankedCandidates: (ranked) => candidates = ranked,
        );
        final visual = await v3.rerank(
          v2Candidates: candidates!,
          v2Result: v2,
          wardrobe: selected,
          diversify: engine.diversify,
        );
        expect(visual.usedVisual, isTrue, reason: visual.fallbackReason);
        expect(visual.outfits, isNotEmpty);
        for (final outfit in visual.outfits) {
          expect(isCompleteOutfit(outfit.items), isTrue);
          expect(
            outfit.items.every(
              (item) => item.sourceId?.startsWith('demo:women_') == true,
            ),
            isTrue,
          );
        }
      } finally {
        await v3.dispose();
        await directory.delete(recursive: true);
      }
    },
  );

  testWidgets('women test mode selects only its source IDs and is read-only', (
    tester,
  ) async {
    final repository = InMemoryWardrobeRepository(
      initialItems: const [
        ClothingItem(
          id: '1',
          sourceId: 'demo:women_001',
          name: 'Women top',
          category: ClothingCategory.tops,
          color: 'White',
          season: ClothingSeason.allSeasons,
        ),
        ClothingItem(
          id: '2',
          sourceId: 'demo:women_004',
          name: 'Women bottom',
          category: ClothingCategory.bottoms,
          color: 'Blue',
          season: ClothingSeason.allSeasons,
        ),
        ClothingItem(
          id: '3',
          sourceId: 'demo:women_011',
          name: 'Women shoes',
          category: ClothingCategory.shoes,
          color: 'White',
          season: ClothingSeason.allSeasons,
        ),
        ClothingItem(
          id: '4',
          sourceId: 'demo:demo_01',
          name: 'Men top',
          category: ClothingCategory.tops,
          color: 'Black',
          season: ClothingSeason.allSeasons,
        ),
        ClothingItem(
          id: '5',
          name: 'Personal shoes',
          category: ClothingCategory.shoes,
          color: 'Brown',
          season: ClothingSeason.allSeasons,
        ),
      ],
    );
    final stylist = _RecordingStylist();
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: repository,
        outfitJournal: InMemoryOutfitJournal(),
        profileStore: _ProfileStore(),
        weatherService: _Weather(),
        stylistService: stylist,
      ),
    );
    await tester.pumpAndSettle();
    Finder tab(String label) => find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(label),
    );
    await tester.tap(tab('Profile'));
    await tester.pumpAndSettle();
    final mode = find.widgetWithText(
      SwitchListTile,
      "Women's demo test wardrobe",
    );
    await tester.ensureVisible(mode);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(find.text('3 items in your wardrobe'), findsOneWidget);
    expect(find.text('Wear History'), findsNothing);

    final outfits = tester.widget<OutfitsScreen>(
      find.byType(OutfitsScreen, skipOffstage: false),
    );
    final selected = await outfits.items;
    expect(selected, hasLength(3));
    expect(
      selected.every(
        (item) => item.sourceId?.startsWith('demo:women_') == true,
      ),
      isTrue,
    );
    expect(outfits.readOnlyTestMode, isTrue);
    expect(
      tester
          .widget<WardrobeScreen>(
            find.byType(WardrobeScreen, skipOffstage: false),
          )
          .readOnlyTestMode,
      isTrue,
    );
    await tester.tap(tab('Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('AI STYLIST'), findsOneWidget);
    await tester.ensureVisible(find.text('Generate Outfits'));
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(find.text('Save Favorite'), findsNothing);
    expect(find.text('I Wore This'), findsNothing);

    await tester.enterText(
      find.byType(TextField).last,
      'A casual outfit for women',
    );
    await tester.ensureVisible(find.text('Generate with AI'));
    await tester.tap(find.text('Generate with AI'));
    await tester.pumpAndSettle();
    expect(find.text('Share with AI Stylist?'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      stylist.receivedWardrobe?.map((item) => item.id).toList(),
      ['1', '2', '3'],
    );
    expect(find.text('AI STYLIST · YOUR OUTFIT'), findsOneWidget);
    expect(find.text('I Wore This'), findsNothing);
    expect(find.byTooltip('Save Favorite'), findsNothing);

    await tester.tap(tab('Profile'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(mode);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(find.text('5 items in your wardrobe'), findsOneWidget);
    expect(
      await tester
          .widget<OutfitsScreen>(
            find.byType(OutfitsScreen, skipOffstage: false),
          )
          .items,
      hasLength(5),
    );
    expect(await repository.getAll(), hasLength(5));
  });
}
