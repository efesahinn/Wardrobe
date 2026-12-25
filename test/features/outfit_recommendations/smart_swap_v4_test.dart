import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/smart_generate_v3.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';
import 'package:wardrobe_plus/features/weather/domain/weather_state.dart';

class _Visual extends SmartGenerateV3 {
  int calls = 0;

  @override
  Future<bool> isEnabled() async => true;

  @override
  Future<SmartGenerateV3Outcome> rerank({
    required List<OutfitRecommendation> v2Candidates,
    required List<OutfitRecommendation> v2Result,
    required List<ClothingItem> wardrobe,
    required List<OutfitRecommendation> Function(List<OutfitRecommendation>)
    diversify,
    Duration? timeBudget,
  }) async {
    calls++;
    return SmartGenerateV3Outcome(
      outfits: v2Candidates.reversed.toList(),
      usedVisual: true,
    );
  }
}

class _InjectingVisual extends _Visual {
  _InjectingVisual(this.shorts);
  final ClothingItem shorts;

  @override
  Future<SmartGenerateV3Outcome> rerank({
    required List<OutfitRecommendation> v2Candidates,
    required List<OutfitRecommendation> v2Result,
    required List<ClothingItem> wardrobe,
    required List<OutfitRecommendation> Function(List<OutfitRecommendation>)
    diversify,
    Duration? timeBudget,
  }) async {
    calls++;
    final first = v2Candidates.first;
    final invalid = OutfitRecommendation(
      [
        for (final item in first.items)
          item.category == ClothingCategory.bottoms ? shorts : item,
      ],
      first.score + 1000,
      true,
    );
    return SmartGenerateV3Outcome(
      outfits: [invalid, ...v2Candidates],
      usedVisual: true,
    );
  }
}

class _Weather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) =>
      Future.error(StateError('offline'));
  @override
  Future<List<WeatherCity>> searchCities(String query) async => const [];
}

class _CoolWeather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async =>
      const CurrentWeather(
        city: WeatherCity.izmir,
        temperatureC: 15,
        apparentTemperatureC: 15,
        precipitationMm: 0,
        weatherCode: 3,
      );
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
  testWidgets(
    'v3 cannot insert shorts at 15 C in Generate, Regenerate or Swap',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final weather = WeatherState(_CoolWeather());
      addTearDown(weather.dispose);
      await weather.refresh();
      const shorts = ClothingItem(
        id: 'shorts',
        name: 'Khaki Utility Shorts',
        category: ClothingCategory.bottoms,
        color: 'Khaki',
        subcategory: 'Shorts',
        season: ClothingSeason.summer,
      );
      final wardrobe = [
        _item('top-a', ClothingCategory.tops),
        _item('top-b', ClothingCategory.tops),
        _item('pants-a', ClothingCategory.bottoms),
        _item('pants-b', ClothingCategory.bottoms),
        shorts,
        _item('shoes', ClothingCategory.shoes),
        _item('shoes-b', ClothingCategory.shoes),
        const ClothingItem(
          id: 'slides',
          name: 'Tan Leather Slides',
          category: ClothingCategory.shoes,
          color: 'Tan',
          subcategory: 'Slides',
          season: ClothingSeason.summer,
        ),
      ];
      final visual = _InjectingVisual(shorts);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OutfitsScreen(
              items: Future.value(wardrobe),
              weatherState: weather,
              smartGenerateV3: visual,
              readOnlyTestMode: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Generate Outfits'));
      await tester.pumpAndSettle();
      expect(find.text('Outfit 1'), findsOneWidget);
      expect(find.text('Outfit 2'), findsNothing);
      expect(find.text('Khaki Utility Shorts'), findsNothing);
      await tester.tap(find.text('Regenerate Outfit'));
      await tester.pumpAndSettle();
      expect(find.text('Outfit 1'), findsOneWidget);
      expect(find.text('Outfit 2'), findsNothing);
      expect(find.text('Khaki Utility Shorts'), findsNothing);
      final selectedPants = ['pants-a', 'pants-b'].firstWhere(
        (id) => find.byKey(ValueKey('outfit-1-$id')).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(ValueKey('outfit-1-$selectedPants')));
      await tester.pumpAndSettle();
      expect(find.text('Khaki Utility Shorts'), findsNothing);
      final otherPants = selectedPants == 'pants-a' ? 'pants-b' : 'pants-a';
      expect(find.widgetWithText(ListTile, otherPants), findsOneWidget);
      await tester.tap(find.byTooltip('Close alternatives'));
      await tester.pumpAndSettle();
      final selectedShoes = ['shoes', 'shoes-b'].firstWhere(
        (id) => find.byKey(ValueKey('outfit-1-$id')).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(ValueKey('outfit-1-$selectedShoes')));
      await tester.pumpAndSettle();
      expect(find.text('Tan Leather Slides'), findsNothing);
      final otherShoes = selectedShoes == 'shoes' ? 'shoes-b' : 'shoes';
      expect(find.widgetWithText(ListTile, otherShoes), findsOneWidget);
    },
  );

  testWidgets('Quick Swap uses visual ranking and leaves other pieces fixed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final weather = WeatherState(_Weather());
    addTearDown(weather.dispose);
    final wardrobe = [
      _item('top-a', ClothingCategory.tops),
      _item('top-b', ClothingCategory.tops),
      _item('top-c', ClothingCategory.tops),
      _item('pants', ClothingCategory.bottoms),
      _item('shoes', ClothingCategory.shoes),
    ];
    final visual = _Visual();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutfitsScreen(
            items: Future.value(wardrobe),
            weatherState: weather,
            smartGenerateV3: visual,
            readOnlyTestMode: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Smart Generate v3'), findsOneWidget);
    await tester.tap(find.text('Regenerate Outfit'));
    await tester.pumpAndSettle();
    expect(visual.calls, 1, reason: 'Regenerate reuses ranked candidates');
    final currentTop = wardrobe
        .where(
          (item) =>
              item.category == ClothingCategory.tops &&
              find.byKey(ValueKey('outfit-1-${item.id}')).evaluate().isNotEmpty,
        )
        .single;
    await tester.tap(find.byKey(ValueKey('outfit-1-${currentTop.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Ranked with visual compatibility (v3).'), findsOneWidget);
    final alternatives = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title! as Text).data)
        .where((name) => name!.startsWith('top-'))
        .toList();
    expect(alternatives, hasLength(2));
    // The fake v3 reverses v2 order, proving the visual order reaches the UI.
    final expected =
        wardrobe
            .where(
              (item) =>
                  item.category == ClothingCategory.tops &&
                  item.id != currentTop.id,
            )
            .map((item) => item.id)
            .toList()
          ..sort((a, b) => b.compareTo(a));
    expect(alternatives, expected);
    await tester.tap(find.widgetWithText(ListTile, alternatives.first!));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outfit-1-pants')), findsOneWidget);
    expect(find.byKey(const ValueKey('outfit-1-shoes')), findsOneWidget);
    expect(
      find.byKey(ValueKey('outfit-1-${alternatives.first}')),
      findsOneWidget,
    );
  });
}
