import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/core/theme/app_theme.dart';
import 'package:wardrobe_plus/features/calendar/domain/calendar_service.dart';
import 'package:wardrobe_plus/features/home/presentation/screens/home_screen.dart';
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

void main() {
  testWidgets('Home shows daily context and exactly two curated cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(),
        weatherService: _Weather(),
        calendarService: _Calendar(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('Wardrobe+'), findsOneWidget);
    expect(find.text('Your day, your style.'), findsOneWidget);
    expect(find.text("Today's Schedule"), findsOneWidget);
    expect(find.textContaining('Partly cloudy'), findsOneWidget);
    expect(find.text('Community Inspiration'), findsOneWidget);
    expect(
      find.text('Curated looks to inspire your next outfit.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('inspiration-Casual')), findsOneWidget);
    expect(find.byKey(const ValueKey('inspiration-Winter')), findsOneWidget);
    expect(find.text('What to wear today?'), findsNothing);
    expect(find.text('Generate Outfit'), findsNothing);
    expect(
      Theme.of(tester.element(find.byType(HomeScreen))).scaffoldBackgroundColor,
      appBackground,
    );
    final casual = tester.getRect(
      find.byKey(const ValueKey('inspiration-Casual')),
    );
    final winter = tester.getRect(
      find.byKey(const ValueKey('inspiration-Winter')),
    );
    expect(casual.top, winter.top);
    expect(casual.right, lessThan(winter.left));
    final photos = tester
        .widgetList<Image>(find.byType(Image))
        .where((image) => image.image is AssetImage)
        .map((image) => (image.image as AssetImage).assetName)
        .toList();
    expect(photos, hasLength(7));
    expect(
      photos,
      containsAll([
        'assets/demo_wardrobe/01_white_t_shirt.png',
        'assets/demo_wardrobe/11_blue_jeans.png',
        'assets/demo_wardrobe/16_white_sneakers.png',
        'assets/demo_wardrobe/05_green_sweater.png',
        'assets/demo_wardrobe/12_black_pants.png',
        'assets/demo_wardrobe/09_black_puffer_jacket.png',
        'assets/demo_wardrobe/17_black_boots.png',
      ]),
    );
  });

  testWidgets('inspiration assets do not change personal wardrobe', (
    tester,
  ) async {
    final repository = InMemoryWardrobeRepository(
      initialItems: const [
        ClothingItem(
          id: 'personal',
          name: 'My shirt',
          category: ClothingCategory.tops,
          color: 'Blue',
          season: ClothingSeason.allSeasons,
        ),
      ],
    );
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: repository,
        weatherService: _Weather(),
        calendarService: _Calendar(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Casual Everyday'));
    expect(find.text('Winter Essentials'), findsOneWidget);
    expect((await repository.getAll()).map((item) => item.id), ['personal']);
  });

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
    await tester.ensureVisible(find.text('Community Inspiration'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
