import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/favorites/presentation/screens/favorites_screen.dart';
import 'package:wardrobe_plus/features/calendar/domain/calendar_service.dart';
import 'package:wardrobe_plus/features/calendar/domain/calendar_state.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/widgets/occasion_row.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/in_memory_outfit_journal.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';
import 'package:wardrobe_plus/features/weather/domain/weather_state.dart';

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

class _Calendar implements CalendarService {
  @override
  Future<CalendarResult> connect() async => _today();
  @override
  Future<CalendarResult> readToday() async => _today();
  CalendarResult _today() => CalendarResult(CalendarStatus.ready, [
    CalendarEvent(
      title: 'Müşteri toplantısı',
      start: DateTime.now(),
      end: DateTime.now().add(const Duration(hours: 1)),
      allDay: false,
    ),
  ]);
}

class _DeniedCalendar implements CalendarService {
  @override
  Future<CalendarResult> connect() async =>
      const CalendarResult(CalendarStatus.denied, []);

  @override
  Future<CalendarResult> readToday() async =>
      const CalendarResult(CalendarStatus.denied, []);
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
  testWidgets('Smart Generate works without calendar access or weather', (
    tester,
  ) async {
    final calendar = CalendarState(_DeniedCalendar());
    final weather = WeatherState(FakeWeather()..fail = true);
    addTearDown(calendar.dispose);
    addTearDown(weather.dispose);
    await calendar.connect();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutfitsScreen(
            items: Future.value([
              item('Top', ClothingCategory.tops),
              item('Bottom', ClothingCategory.bottoms),
              item('Shoes', ClothingCategory.shoes),
            ]),
            weatherState: weather,
            calendarState: calendar,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(
      find.text('Weather was not considered for these recommendations.'),
      findsOneWidget,
    );
  });

  testWidgets('calendar suggests Business; user accepts or overrides it', (
    tester,
  ) async {
    final calendar = CalendarState(_Calendar());
    final weather = WeatherState(FakeWeather());
    addTearDown(calendar.dispose);
    addTearDown(weather.dispose);
    await calendar.connect();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutfitsScreen(
            items: Future.value([
              item('Top', ClothingCategory.tops),
              item('Bottom', ClothingCategory.bottoms),
              item('Shoes', ClothingCategory.shoes),
            ]),
            weatherState: weather,
            calendarState: calendar,
            preferredStyles: const {OutfitOccasion.casual},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Suggested: Business'), findsOneWidget);
    await tester.tap(find.text('Use'));
    await tester.pumpAndSettle();
    expect(tester.widget<OccasionRow>(find.byType(OccasionRow)).selected, {
      OutfitOccasion.business,
    });
    await tester.tap(find.text('Casual'));
    await tester.pumpAndSettle();
    expect(tester.widget<OccasionRow>(find.byType(OccasionRow)).selected, {
      OutfitOccasion.casual,
    });
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('saved style preferences for Casual'),
      findsOneWidget,
    );
  });

  testWidgets('wear and favorite save the final swapped outfit once', (
    tester,
  ) async {
    final journal = InMemoryOutfitJournal();
    final wardrobe = InMemoryWardrobeRepository(
      initialItems: [
        item('Top A', ClothingCategory.tops),
        item('Top B', ClothingCategory.tops),
        item('Bottom', ClothingCategory.bottoms),
        item('Shoes', ClothingCategory.shoes),
      ],
    );
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: wardrobe,
        outfitJournal: journal,
        weatherService: FakeWeather(),
      ),
    );
    await tester.pumpAndSettle();
    await selectTab(tester, 'Outfits');
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    final original = find.byKey(const ValueKey('outfit-1-Top A'));
    await tester.ensureVisible(original);
    await tester.tap(
      find.descendant(of: original, matching: find.byType(InkWell)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Top B'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('I Wore This').first);
    await tester.tap(find.text('I Wore This').first);
    await tester.pumpAndSettle();
    expect((await journal.history()).single.pieces.map((piece) => piece.id), [
      'Top B',
      'Bottom',
      'Shoes',
    ]);
    expect(find.text('Worn'), findsWidgets);
    await tester.ensureVisible(find.text('Save Favorite').first);
    await tester.tap(find.text('Save Favorite').first);
    await tester.pumpAndSettle();
    expect((await journal.favorites()).single.pieces.first.id, 'Top B');
    await wardrobe.delete('Top B');
    await tester.pumpWidget(
      MaterialApp(
        home: FavoritesScreen(journal: journal, wardrobe: wardrobe),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Top B (removed)'), findsOneWidget);
  });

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
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Ankara',
    );
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ankara').last);
    await tester.pumpAndSettle();
    await selectTab(tester, 'Outfits');
    expect(find.textContaining('Ankara: 9.0°C'), findsOneWidget);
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

  testWidgets(
    'quick swap keeps other pieces, handles no alternatives and invalidates on weather',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final wardrobe = InMemoryWardrobeRepository(
        initialItems: [
          ClothingItem(
            id: 't1',
            name: 'Casual shirt',
            category: ClothingCategory.tops,
            color: 'Blue',
            season: ClothingSeason.allSeasons,
            style: 'Casual',
          ),
          ClothingItem(
            id: 't2',
            name: 'Business shirt',
            category: ClothingCategory.tops,
            color: 'White',
            season: ClothingSeason.allSeasons,
            style: 'Business',
          ),
          item('Trousers', ClothingCategory.bottoms),
          item('Shoes', ClothingCategory.shoes),
        ],
      );
      await tester.pumpWidget(
        WardrobeApp(
          wardrobeRepository: wardrobe,
          weatherService: FakeWeather(),
        ),
      );
      await tester.pumpAndSettle();
      await selectTab(tester, 'Outfits');
      await tester.tap(find.text('Generate Outfits'));
      await tester.pumpAndSettle();
      final top = find.byKey(const ValueKey('outfit-1-t1'));
      expect(
        find.descendant(of: top, matching: find.byIcon(Icons.swap_horiz)),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('Swap Casual shirt')),
        findsOneWidget,
      );
      await tester.ensureVisible(top);
      await tester.tap(
        find.descendant(of: top, matching: find.byType(InkWell)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Swap Casual shirt'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Business shirt'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('outfit-1-t2')), findsOneWidget);
      expect(find.byKey(const ValueKey('outfit-1-Trousers')), findsOneWidget);
      expect(find.byKey(const ValueKey('outfit-1-Shoes')), findsOneWidget);
      final bottom = find.byKey(const ValueKey('outfit-1-Trousers'));
      await tester.ensureVisible(bottom);
      await tester.tap(
        find.descendant(of: bottom, matching: find.byType(InkWell)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('No other bottoms'), findsOneWidget);
      await tester.tap(find.byTooltip('Close alternatives'));
      await tester.pumpAndSettle();
      final state = tester
          .widget<OutfitsScreen>(find.byType(OutfitsScreen))
          .weatherState;
      await state.selectCity(
        const WeatherCity('Ankara', 'Türkiye', 39.93, 32.86),
      );
      await tester.pumpAndSettle();
      expect(find.text('Outfit 1'), findsNothing);
      await tester.ensureVisible(find.text('Business'));
      await tester.tap(find.text('Business'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Generate Outfits'));
      await tester.tap(find.text('Generate Outfits'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('outfit-1-t2')), findsOneWidget);
      await tester.ensureVisible(find.text('Casual'));
      await tester.tap(find.text('Casual'));
      await tester.pumpAndSettle();
      expect(find.text('Outfit 1'), findsNothing);
      semantics.dispose();
    },
  );

  testWidgets('new wardrobe snapshot clears generated outfits', (tester) async {
    final weather = WeatherState(FakeWeather());
    addTearDown(weather.dispose);
    final first = Future.value([
      item('Top', ClothingCategory.tops),
      item('Bottom', ClothingCategory.bottoms),
      item('Shoes', ClothingCategory.shoes),
    ]);
    Future<void> show(Future<List<ClothingItem>> items) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutfitsScreen(items: items, weatherState: weather),
        ),
      ),
    );
    await show(first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    await show(Future.value([]));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsNothing);
  });
}
