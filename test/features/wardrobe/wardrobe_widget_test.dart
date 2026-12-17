import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/core/theme/app_theme.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/wardrobe/data/development_clothing_analysis_service.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/data/local_image_quality_service.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_analysis_service.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/gallery_image_picker.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/screens/wardrobe_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/screens/clothing_detail_screen.dart';

class FailingWardrobeRepository extends InMemoryWardrobeRepository {
  var loadAttempts = 0;

  @override
  Future<List<ClothingItem>> getAll() async {
    loadAttempts++;
    throw FileSystemException('Storage unavailable');
  }
}

Future<void> start(
  WidgetTester tester,
  InMemoryWardrobeRepository repository, {
  PickClothingImage? picker,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme,
      home: Scaffold(
        body: SafeArea(
          child: WardrobeScreen(
            repository: repository,
            pickImage: picker ?? () async => null,
            checkImageQuality: (_) async =>
                ImageQualityReport(width: 1200, height: 1200, issues: const []),
            analysisService: const DevelopmentClothingAnalysisService(
              suggestion: ClothingAnalysisSuggestion(
                category: ClothingCategory.tops,
                color: 'Blue',
                season: ClothingSeason.summer,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapText(WidgetTester tester, String text) async {
  if (find.text(text).evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      find.text(text),
      160,
      scrollable: find.byType(Scrollable).last,
    );
  }
  final finder = find.text(text).last;
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> selectCategory(
  WidgetTester tester,
  ClothingCategory category,
) async {
  final card = find.byKey(ValueKey(category));
  await tester.ensureVisible(card);
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: card, matching: find.byType(InkWell)));
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  if (field.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      field,
      160,
      scrollable: find.byType(Scrollable).last,
    );
  }
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String label, String option) async {
  final field = find.byWidgetPredicate(
    (widget) =>
        widget is DropdownButtonFormField &&
        widget.decoration.labelText == label,
  );
  if (field.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      field,
      160,
      scrollable: find.byType(Scrollable).last,
    );
  }
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tapText(tester, option);
}

void smallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 480);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  testWidgets('storage initialization failures show a retry state', (
    tester,
  ) async {
    final repository = FailingWardrobeRepository();
    await start(tester, repository);

    expect(find.text('Could not load your wardrobe.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(repository.loadAttempts, 1);
    await tester.ensureVisible(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(repository.loadAttempts, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Details swipes expose information and actions on a small screen',
    (tester) async {
      smallScreen(tester);
      final repository = InMemoryWardrobeRepository.seeded();
      final item = (await repository.getAll()).first;
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme,
          home: ClothingDetailScreen(item: item, repository: repository),
        ),
      );
      await tester.pumpAndSettle();

      final scrollable = find.descendant(
        of: find.byType(ClothingDetailScreen),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.pixels, 0);
      expect(position.maxScrollExtent, greaterThan(0));
      expect(find.text('Delete clothing').hitTestable(), findsNothing);

      // Start the gesture on the clothing image, rather than using ensureVisible.
      await tester.dragFrom(const Offset(160, 220), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(find.text('Category: Tops').hitTestable(), findsOneWidget);

      await tester.drag(scrollable, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.text('Color: White').hitTestable(), findsOneWidget);
      expect(find.text('Season: All seasons').hitTestable(), findsOneWidget);
      expect(find.text('Size: Not specified'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Edit clothing'),
        160,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Edit clothing').hitTestable(), findsOneWidget);
      expect(find.text('Delete clothing').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Edit clothing'));
      await tester.pumpAndSettle();
      expect(find.text('Edit clothing'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete clothing'));
      await tester.pumpAndSettle();
      expect(find.text('Delete clothing?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await repository.getAll()).length, 3);

      await tester.drag(scrollable, const Offset(0, 800));
      await tester.pumpAndSettle();
      expect(position.pixels, 0);
      expect(
        find.bySemanticsLabel('Photo of White cotton shirt'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Wardrobe filter and data survive tab switches in the app shell',
    (tester) async {
      await tester.pumpWidget(
        WardrobeApp(wardrobeRepository: InMemoryWardrobeRepository.seeded()),
      );
      await tester.pumpAndSettle();
      Finder tab(String label) => find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      );
      await tester.tap(tab('Wardrobe'));
      await tester.pumpAndSettle();
      await selectCategory(tester, ClothingCategory.tops);
      await tapText(tester, 'White cotton shirt');
      await tapText(tester, 'Edit clothing');
      await enter(tester, 'Name', 'Edited sample shirt');
      await tapText(tester, 'Save clothing');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(tab('Home'));
      await tester.pumpAndSettle();
      await tester.tap(tab('Wardrobe'));
      await tester.pumpAndSettle();
      expect(find.text('Edited sample shirt'), findsOneWidget);
      expect(find.text('Indigo jeans'), findsNothing);
      await tapText(tester, 'All Items');
      expect(find.text('Indigo jeans'), findsOneWidget);
    },
  );
  testWidgets('Browse sample grid, filter, show no matches, and restore All', (
    tester,
  ) async {
    final repo = InMemoryWardrobeRepository.seeded();
    await start(tester, repo);
    await tester.scrollUntilVisible(
      find.text('White cotton shirt'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('White cotton shirt'), findsOneWidget);
    await selectCategory(tester, ClothingCategory.bottoms);
    await tester.scrollUntilVisible(
      find.text('Indigo jeans'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Indigo jeans'), findsOneWidget);
    expect(find.text('White cotton shirt'), findsNothing);
    await selectCategory(tester, ClothingCategory.dresses);
    expect(find.text('No matching clothing'), findsOneWidget);
    await tapText(tester, 'All Items');
    await tester.scrollUntilVisible(
      find.text('White cotton shirt'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('White cotton shirt'), findsOneWidget);
  });

  testWidgets(
    'category surfaces and selected filters keep dark readable text',
    (tester) async {
      await start(tester, InMemoryWardrobeRepository.seeded());
      final tops = find.byKey(const ValueKey(ClothingCategory.tops));
      expect(tester.widget<Card>(tops).color, const Color(0xFFF4EFE7));
      await selectCategory(tester, ClothingCategory.tops);
      expect(tester.widget<Card>(tops).color, appSelected);
      final selectedCard = tester.widget<Card>(tops);
      expect((selectedCard.shape as RoundedRectangleBorder).side.color, appInk);
      await tapText(tester, 'All Items');
      final all = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'All Items'),
      );
      expect(all.selected, isTrue);
      expect(all.selectedColor, appSelected);
      expect(all.labelStyle!.color, appInk);
    },
  );

  testWidgets(
    'Recently Added shows four, categories count and grid uses two columns',
    (tester) async {
      final repo = InMemoryWardrobeRepository(
        initialItems: [
          for (var index = 1; index <= 5; index++)
            ClothingItem(
              id: 'item-$index',
              name: 'Item $index',
              category: ClothingCategory.tops,
              color: 'Blue',
              season: ClothingSeason.allSeasons,
            ),
        ],
      );
      await start(tester, repo);
      expect(find.text('My Wardrobe'), findsOneWidget);
      expect(find.text('5 items'), findsOneWidget);
      final tops = find.byKey(const ValueKey(ClothingCategory.tops));
      expect(
        find.descendant(of: tops, matching: find.text('5')),
        findsOneWidget,
      );
      SliverGrid grid() => tester.widget<SliverGrid>(find.byType(SliverGrid));
      expect(
        (grid().delegate as SliverChildBuilderDelegate).estimatedChildCount,
        4,
      );
      expect(
        (grid().gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        2,
      );
      await tester.scrollUntilVisible(
        find.text('Item 5'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Item 5'), findsOneWidget);
      expect(find.text('Item 1'), findsNothing);
      await tapText(tester, 'All Items');
      expect(
        (grid().delegate as SliverChildBuilderDelegate).estimatedChildCount,
        5,
      );
      await tester.scrollUntilVisible(
        find.text('Item 1'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Item 1'), findsOneWidget);
    },
  );

  testWidgets('Validate empty and whitespace fields without creating an item', (
    tester,
  ) async {
    smallScreen(tester);
    final repo = InMemoryWardrobeRepository();
    await start(tester, repo);
    await tapText(tester, 'Add clothing');
    await enter(tester, 'Name', '   ');
    await enter(tester, 'Color', '   ');
    await tapText(tester, 'Save clothing');
    expect(find.text('Enter a clothing name.'), findsNothing);
    expect(find.text('Enter a color.'), findsOneWidget);
    expect(find.text('Choose a category.'), findsOneWidget);
    expect(find.text('Choose a season.'), findsOneWidget);
    expect(await repo.getAll(), isEmpty);
  });

  testWidgets('Add clothing with gallery selection and view details', (
    tester,
  ) async {
    final repo = InMemoryWardrobeRepository();
    var picks = 0;
    await start(
      tester,
      repo,
      picker: () async {
        picks++;
        return '/missing-image.jpg';
      },
    );
    await tapText(tester, 'Add clothing');
    await tapText(tester, 'Choose gallery image');
    await tapText(tester, 'Confirm metadata');
    expect(picks, 1);
    expect(find.text('Remove image'), findsOneWidget);
    await enter(tester, 'Name', 'Blue linen shirt');
    await choose(tester, 'Category', 'Tops');
    await enter(tester, 'Subcategory (optional)', 'Linen shirt');
    await enter(tester, 'Style (optional)', 'Smart casual');
    await choose(tester, 'Size (optional)', 'M');
    await enter(tester, 'Color', 'Blue');
    await choose(tester, 'Season', 'Summer');
    await tapText(tester, 'Save clothing');
    expect(find.text('Blue linen shirt'), findsOneWidget);
    expect((await repo.getAll()).single.imageReference, '/missing-image.jpg');
    await tapText(tester, 'Blue linen shirt');
    expect(find.text('Clothing details'), findsOneWidget);
    expect(find.text('Category: Tops'), findsOneWidget);
    expect(find.text('Subcategory: Linen shirt'), findsOneWidget);
    expect(find.text('Style: Smart casual'), findsOneWidget);
    expect(find.text('Size: M'), findsOneWidget);
    expect(find.text('Color: Blue'), findsOneWidget);
    expect(find.text('Season: Summer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Edit displays repository-normalized metadata and refreshes detail',
    (tester) async {
      final repo = InMemoryWardrobeRepository();
      final original = await repo.create(
        name: 'Old shirt',
        category: ClothingCategory.tops,
        color: 'White',
        season: ClothingSeason.spring,
        size: 'S',
        subcategory: 'T-shirt',
        style: 'Casual',
        imageReference: '/missing.jpg',
      );
      await start(tester, repo);
      await tapText(tester, 'Old shirt');
      await tapText(tester, 'Edit clothing');
      expect(find.widgetWithText(TextFormField, 'Old shirt'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'T-shirt'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Casual'), findsOneWidget);
      expect(find.text('S'), findsOneWidget);
      await tapText(tester, 'Remove image');
      await enter(tester, 'Name', 'Updated jacket');
      await choose(tester, 'Category', 'Outerwear');
      await enter(tester, 'Subcategory (optional)', '  Rain jacket  ');
      await enter(tester, 'Style (optional)', '  Outdoor  ');
      await enter(tester, 'Size (optional)', '  Regular  ');
      await enter(tester, 'Color', 'Olive');
      await choose(tester, 'Season', 'Winter');
      await tapText(tester, 'Save clothing');
      expect(find.text('Updated jacket'), findsOneWidget);
      expect(find.text('Category: Outerwear'), findsOneWidget);
      expect(find.text('Subcategory: Rain jacket'), findsOneWidget);
      expect(find.text('Style: Outdoor'), findsOneWidget);
      expect(find.text('Size: Regular'), findsOneWidget);
      expect(find.text('Color: Olive'), findsOneWidget);
      expect(find.text('Season: Winter'), findsOneWidget);
      final stored = (await repo.getById(original.id))!;
      expect(stored.subcategory, 'Rain jacket');
      expect(stored.style, 'Outdoor');
      expect(stored.size, 'Regular');
      expect(stored.imageReference, isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Updated jacket'), findsOneWidget);
      expect(find.text('Old shirt'), findsNothing);
    },
  );

  testWidgets('Bottom size validation accepts numeric and W/L formats', (
    tester,
  ) async {
    final repo = InMemoryWardrobeRepository();
    await start(tester, repo);
    await tapText(tester, 'Add clothing');
    await enter(tester, 'Name', 'Black trousers');
    await choose(tester, 'Category', 'Bottoms');
    await enter(tester, 'Size (optional)', 'Medium');
    await enter(tester, 'Color', 'Black');
    await choose(tester, 'Season', 'All seasons');
    await tapText(tester, 'Save clothing');
    expect(
      find.text('Use a number or W/L size, such as 32 or W32/L34.'),
      findsOneWidget,
    );
    expect(await repo.getAll(), isEmpty);

    await enter(tester, 'Size (optional)', 'W32/L34');
    await tapText(tester, 'Save clothing');
    expect((await repo.getAll()).single.size, 'W32/L34');
    expect(find.text('Black trousers'), findsOneWidget);
  });

  testWidgets('Delete requires confirmation and refreshes the empty list', (
    tester,
  ) async {
    final repo = InMemoryWardrobeRepository();
    await repo.create(
      name: 'Shirt',
      category: ClothingCategory.tops,
      color: 'White',
      season: ClothingSeason.summer,
    );
    await start(tester, repo);
    await tapText(tester, 'Shirt');
    await tapText(tester, 'Delete clothing');
    await tapText(tester, 'Cancel');
    expect((await repo.getAll()).length, 1);
    expect(find.text('Clothing details'), findsOneWidget);
    await tapText(tester, 'Delete clothing');
    await tapText(tester, 'Delete');
    expect(await repo.getAll(), isEmpty);
    await tester.scrollUntilVisible(
      find.text('Your wardrobe is empty'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Your wardrobe is empty'), findsOneWidget);
  });

  testWidgets('Gallery cancellation and leaving a form do not change storage', (
    tester,
  ) async {
    final repo = InMemoryWardrobeRepository.seeded();
    await start(tester, repo);
    await tapText(tester, 'Add clothing');
    await tapText(tester, 'Choose gallery image');
    expect(find.text('Remove image'), findsNothing);
    await enter(tester, 'Name', 'Unsaved shirt');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect((await repo.getAll()).length, 3);
    expect(find.text('Unsaved shirt'), findsNothing);
  });

  testWidgets('Gallery failure displays actionable feedback', (tester) async {
    await start(
      tester,
      InMemoryWardrobeRepository(),
      picker: () async => throw Exception('Gallery unavailable'),
    );
    await tapText(tester, 'Add clothing');
    await tapText(tester, 'Choose gallery image');
    expect(
      find.text(
        'Could not open the gallery. Check photo access and try again.',
      ),
      findsOneWidget,
    );
    expect(find.text('Choose gallery image'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CRUD layouts support a small screen with large text', (
    tester,
  ) async {
    smallScreen(tester);
    await start(tester, InMemoryWardrobeRepository.seeded());
    await tapText(tester, 'White cotton shirt');
    expect(tester.takeException(), isNull);
    await tapText(tester, 'Edit clothing');
    await enter(tester, 'Name', 'Large text shirt');
    await choose(tester, 'Season', 'Winter');
    await tapText(tester, 'Save clothing');
    expect(tester.takeException(), isNull);
    await tapText(tester, 'Delete clothing');
    expect(tester.takeException(), isNull);
    await tapText(tester, 'Cancel');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
