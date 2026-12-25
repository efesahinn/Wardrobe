import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/in_memory_outfit_journal.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/stylist_service.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';
import 'package:wardrobe_plus/features/weather/domain/weather_state.dart';

class _OfflineWeather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) =>
      Future.error(StateError('offline'));
  @override
  Future<List<WeatherCity>> searchCities(String query) async => const [];
}

class _CoolWeather implements WeatherService {
  _CoolWeather(this.temperature);
  final double temperature;
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async => CurrentWeather(
    city: city,
    temperatureC: temperature,
    apparentTemperatureC: temperature,
    precipitationMm: 0,
    weatherCode: 3,
  );
  @override
  Future<List<WeatherCity>> searchCities(String query) async => const [];
}

class _TwoOutfitStylist implements StylistService {
  @override
  bool get isAvailable => true;
  @override
  Future<List<StylistOutfit>> recommend({
    required String prompt,
    required List<ClothingItem> wardrobe,
    CurrentWeather? weather,
  }) async => [
    StylistOutfit([wardrobe[0], wardrobe[2], wardrobe[4]], 'First look.'),
    StylistOutfit([wardrobe[1], wardrobe[3], wardrobe[4]], 'Second look.'),
  ];
}

ClothingItem _item(String id, ClothingCategory category) => ClothingItem(
  id: id,
  name: id,
  category: category,
  color: 'Black',
  season: ClothingSeason.allSeasons,
);

void main() {
  testWidgets('Smart Generate replaces an earlier two-outfit result at 14 C', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final weather = WeatherState(_CoolWeather(14));
    addTearDown(weather.dispose);
    await weather.refresh();
    final wardrobe = [
      _item('top-a', ClothingCategory.tops),
      _item('top-b', ClothingCategory.tops),
      _item('pants', ClothingCategory.bottoms),
      const ClothingItem(
        id: 'shorts',
        name: 'Khaki Utility Shorts',
        category: ClothingCategory.bottoms,
        color: 'Khaki',
        subcategory: 'Shorts',
        season: ClothingSeason.summer,
      ),
      _item('shoes', ClothingCategory.shoes),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutfitsScreen(
            items: Future.value(wardrobe),
            weatherState: weather,
            stylistService: _TwoOutfitStylist(),
            stylistPrompt: 'Two looks',
            stylistConsent: true,
            stylistRequest: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Outfit 2'), findsOneWidget);
    await tester.ensureVisible(find.text('Generate Outfits'));
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(find.text('Outfit 2'), findsNothing);
    expect(find.text('Khaki Utility Shorts'), findsNothing);
    final regenerate = find.widgetWithText(FilledButton, 'Regenerate Outfit');
    expect(regenerate, findsOneWidget);
    expect(tester.widget<FilledButton>(regenerate).onPressed, isNotNull);
    await tester.ensureVisible(regenerate);
    await tester.tap(regenerate);
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(find.text('Outfit 2'), findsNothing);
    expect(find.text('Khaki Utility Shorts'), findsNothing);
  });

  testWidgets('one outfit, regenerate differs, neither action records wear', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final weather = WeatherState(_OfflineWeather());
    addTearDown(weather.dispose);
    final journal = InMemoryOutfitJournal();
    final wardrobe = [
      _item('top-a', ClothingCategory.tops),
      _item('top-b', ClothingCategory.tops),
      _item('top-c', ClothingCategory.tops),
      _item('pants', ClothingCategory.bottoms),
      _item('shoes', ClothingCategory.shoes),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutfitsScreen(
            items: Future.value(wardrobe),
            weatherState: weather,
            journal: journal,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(find.text('Outfit 2'), findsNothing);
    final first = wardrobe
        .where(
          (item) =>
              item.category == ClothingCategory.tops &&
              find.byKey(ValueKey('outfit-1-${item.id}')).evaluate().isNotEmpty,
        )
        .single
        .id;
    await tester.tap(find.text('Regenerate Outfit'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(find.text('Outfit 2'), findsNothing);
    expect(find.byKey(ValueKey('outfit-1-$first')), findsNothing);
    expect(await journal.history(), isEmpty);
  });

  testWidgets('insufficient Sport pieces show a clear explanation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final weather = WeatherState(_OfflineWeather());
    addTearDown(weather.dispose);
    final wardrobe = [
      const ClothingItem(
        id: 'shirt',
        name: 'Formal Shirt',
        category: ClothingCategory.tops,
        color: 'White',
        season: ClothingSeason.allSeasons,
        subcategory: 'Shirt',
        style: 'Formal',
      ),
      const ClothingItem(
        id: 'skirt',
        name: 'Formal Skirt',
        category: ClothingCategory.bottoms,
        color: 'Black',
        season: ClothingSeason.allSeasons,
        subcategory: 'Skirt',
        style: 'Formal',
      ),
      _item('shoes', ClothingCategory.shoes),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutfitsScreen(
            items: Future.value(wardrobe),
            weatherState: weather,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sport'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Not enough suitable clothing for Sport'),
      findsOneWidget,
    );
  });
}
