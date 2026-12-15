import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/core/theme/app_theme.dart';
import 'package:wardrobe_plus/features/calendar/domain/calendar_service.dart';
import 'package:wardrobe_plus/features/home/presentation/screens/home_screen.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

class _Weather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async => CurrentWeather(
    city: city,
    temperatureC: 22,
    apparentTemperatureC: 21,
    precipitationMm: 0,
    weatherCode: 2,
  );
  @override
  Future<List<WeatherCity>> searchCities(String query) async => [];
}

class _Calendar implements CalendarService {
  @override
  Future<CalendarResult> connect() async =>
      const CalendarResult(CalendarStatus.empty, []);
  @override
  Future<CalendarResult> readToday() async =>
      const CalendarResult(CalendarStatus.empty, []);
}

ClothingItem _item(String id, ClothingCategory category) => ClothingItem(
  id: id,
  name: id,
  category: category,
  color: 'Black',
  season: ClothingSeason.allSeasons,
);

void main() {
  testWidgets('Home shows daily context and CTA without wardrobe sections', (
    tester,
  ) async {
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(),
        weatherService: _Weather(),
        calendarService: _Calendar(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('Wardrobe+'), findsOneWidget);
    expect(find.text('Your day, your style.'), findsOneWidget);
    expect(
      find.text(
        MaterialLocalizations.of(tester.element(find.byType(HomeScreen)))
            .formatFullDate(DateTime.now()),
      ),
      findsOneWidget,
    );
    expect(find.text("Today's Schedule"), findsOneWidget);
    expect(find.text('What to wear today?'), findsOneWidget);
    expect(find.text('Generate Outfit'), findsOneWidget);
    expect(find.textContaining('Partly cloudy'), findsOneWidget);
    for (final text in [
      'Add clothing',
      'View all',
      'Total clothing items',
      'Categories',
      'Recently added',
    ]) {
      expect(
        find.descendant(of: find.byType(HomeScreen), matching: find.text(text)),
        findsNothing,
      );
    }
    expect(
      Theme.of(tester.element(find.byType(HomeScreen))).scaffoldBackgroundColor,
      appBackground,
    );
  });

  testWidgets(
    'dashboard CTA opens Outfits and generates with current occasion',
    (tester) async {
      final wardrobe = InMemoryWardrobeRepository(
        initialItems: [
          _item('Shirt', ClothingCategory.tops),
          _item('Trousers', ClothingCategory.bottoms),
          _item('Shoes', ClothingCategory.shoes),
        ],
      );
      await tester.pumpWidget(
        WardrobeApp(
          wardrobeRepository: wardrobe,
          weatherService: _Weather(),
          calendarService: _Calendar(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Generate Outfit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Generate Outfit'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      expect(find.byType(OutfitsScreen), findsOneWidget);
      expect(find.text('Outfit 1'), findsOneWidget);
      expect(find.textContaining('Shirt'), findsOneWidget);
    },
  );

  testWidgets('Home remains scrollable at large text size', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(),
        weatherService: _Weather(),
        calendarService: _Calendar(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Generate Outfit'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home local generation clears an old Outfits prompt', (
    tester,
  ) async {
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(
          initialItems: [
            _item('Shirt', ClothingCategory.tops),
            _item('Trousers', ClothingCategory.bottoms),
            _item('Shoes', ClothingCategory.shoes),
          ],
        ),
        weatherService: _Weather(),
        calendarService: _Calendar(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Outfits'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Old request');
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Home'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Generate Outfit'));
    await tester.tap(find.text('Generate Outfit'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller?.text,
      isEmpty,
    );
    expect(find.text('Outfit 1'), findsOneWidget);
  });
}
