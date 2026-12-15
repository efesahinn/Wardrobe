import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

class FakeWeather implements WeatherService {
  bool fail = false;
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async {
    if (fail) throw StateError('offline');
    return CurrentWeather(
      city: city,
      temperatureC: 9,
      apparentTemperatureC: 7,
      precipitationMm: 0,
      weatherCode: 3,
    );
  }

  @override
  Future<List<WeatherCity>> searchCities(String query) async => [
    const WeatherCity('Ankara', 'Türkiye', 39.93, 32.86),
  ];
}

ClothingItem item(String id, ClothingCategory category) => ClothingItem(
  id: id,
  name: id,
  category: category,
  color: 'Black',
  season: ClothingSeason.allSeasons,
);

Future<void> selectTab(WidgetTester tester, String name) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(name)),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home city and current weather are shared with Outfits', (
    tester,
  ) async {
    final weather = FakeWeather();
    final wardrobe = InMemoryWardrobeRepository(
      initialItems: [
        item('Shirt', ClothingCategory.tops),
        item('Trousers', ClothingCategory.bottoms),
        item('Shoes', ClothingCategory.shoes),
      ],
    );
    await tester.pumpWidget(
      WardrobeApp(wardrobeRepository: wardrobe, weatherService: weather),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose city'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Ankara');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ankara').last);
    await tester.pumpAndSettle();
    await selectTab(tester, 'Outfits');
    expect(find.text('Ankara: 9.0°C'), findsOneWidget);
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(find.textContaining('Shirt'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
  });

  testWidgets('weather failure permits recommendations with explicit notice', (
    tester,
  ) async {
    final weather = FakeWeather()..fail = true;
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(
          initialItems: [
            item('Dress', ClothingCategory.dresses),
            item('Shoes', ClothingCategory.shoes),
          ],
        ),
        weatherService: weather,
      ),
    );
    await tester.pumpAndSettle();
    await selectTab(tester, 'Outfits');
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(
      find.text('Weather was not considered for these recommendations.'),
      findsOneWidget,
    );
  });
}
