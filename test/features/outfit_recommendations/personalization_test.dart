import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/calendar/domain/calendar_service.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/calendar_occasion.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/widgets/occasion_row.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

ClothingItem item(String id, ClothingCategory category, {String? style}) =>
    ClothingItem(
      id: id,
      name: id,
      category: category,
      color: 'Black',
      season: ClothingSeason.allSeasons,
      style: style,
    );

CalendarEvent event(String title, DateTime start) => CalendarEvent(
  title: title,
  start: start,
  end: start.add(const Duration(hours: 1)),
  allDay: false,
);

void main() {
  testWidgets('four occasion controls fit one compact row', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OccasionRow(
            selected: {OutfitOccasion.casual},
            onSelected: null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final occasion in OutfitOccasion.values) {
      expect(find.text(occasion.label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  test('local Turkish and English calendar keywords suggest an occasion', () {
    final today = DateTime(2026, 12, 15);
    expect(
      suggestOccasion([event('Müşteri toplantısı', today)], today)?.occasion,
      OutfitOccasion.business,
    );
    expect(
      suggestOccasion([event('Wedding', today)], today)?.occasion,
      OutfitOccasion.formal,
    );
    expect(
      suggestOccasion([event('Koşu', today)], today)?.occasion,
      OutfitOccasion.sport,
    );
    expect(
      suggestOccasion([
        event('Meeting', today.subtract(const Duration(days: 1))),
      ], today),
      isNull,
    );
    expect(suggestOccasion([event('Unrelated', today)], today), isNull);
  });

  test('saved preferences adjust ranking within an explicit occasion', () {
    final wardrobe = [
      item('business', ClothingCategory.tops, style: 'Business'),
      item('business-casual', ClothingCategory.tops, style: 'Business Casual'),
      item('bottom', ClothingCategory.bottoms),
      item('shoes', ClothingCategory.shoes),
    ];
    final result = const OutfitEngine().recommend(
      wardrobe: wardrobe,
      occasion: OutfitOccasion.business,
      season: ClothingSeason.winter,
      preferredStyles: {OutfitOccasion.casual},
    );
    expect(result.first.items.first.id, 'business-casual');
    expect(result.first.items, contains(wardrobe[2]));
  });

  test('saved outfits require owned complete garments', () {
    final shirt = item('shirt', ClothingCategory.tops);
    final trousers = item('trousers', ClothingCategory.bottoms);
    final shoes = item('shoes', ClothingCategory.shoes);
    expect(isCompleteOutfit([shirt, trousers, shoes]), isTrue);
    expect(isCompleteOutfit([shirt, shoes]), isFalse);
    expect(isCompleteOutfit([shirt, trousers, shoes, shoes]), isFalse);
  });
}
