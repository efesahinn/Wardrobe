import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/in_memory_outfit_journal.dart';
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

ClothingItem _item(String id, ClothingCategory category) => ClothingItem(
  id: id,
  name: id,
  category: category,
  color: 'Black',
  season: ClothingSeason.allSeasons,
);

void main() {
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
