import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/home/presentation/screens/home_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/screens/clothing_detail_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/screens/clothing_form_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/widgets/clothing_image.dart';

class _TrackingRepository extends InMemoryWardrobeRepository {
  _TrackingRepository({super.initialItems});

  int reads = 0;
  Future<List<ClothingItem>>? nextRead;

  @override
  Future<List<ClothingItem>> getAll() {
    reads++;
    final result = nextRead;
    nextRead = null;
    return result ?? super.getAll();
  }
}

Finder _within(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder _homeText(String text) =>
    _within(find.byType(HomeScreen), find.text(text));

void _expectTotal(int count) {
  final summary = find.widgetWithText(Card, 'Total clothing items');
  expect(_within(summary, find.text('$count')), findsOneWidget);
}

Future<void> _start(
  WidgetTester tester,
  InMemoryWardrobeRepository repository,
) async {
  await tester.pumpWidget(WardrobeApp(wardrobeRepository: repository));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final finder = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(finder);
  await tester.enterText(finder, value);
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String label, String option) async {
  final finder = find.byWidgetPredicate(
    (widget) =>
        widget is DropdownButtonFormField &&
        widget.decoration.labelText == label,
  );
  await _tap(tester, finder);
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

ClothingItem _item(
  String id,
  String name,
  ClothingCategory category, {
  String? photo,
}) => ClothingItem(
  id: id,
  name: name,
  category: category,
  color: 'Blue',
  season: ClothingSeason.allSeasons,
  imageReference: photo,
);

void main() {
  testWidgets('empty wardrobe prompts the user to add a first item', (
    tester,
  ) async {
    await _start(tester, InMemoryWardrobeRepository());

    expect(_homeText('Wardrobe+'), findsOneWidget);
    expect(_homeText('Your wardrobe is empty'), findsOneWidget);
    expect(
      _homeText('Add your first clothing item to get started.'),
      findsOneWidget,
    );
    expect(_homeText('Add clothing').hitTestable(), findsOneWidget);
    expect(_homeText('Recently added'), findsNothing);
    _expectTotal(0);
  });

  testWidgets('total and all six category counts use saved items', (
    tester,
  ) async {
    await _start(
      tester,
      InMemoryWardrobeRepository(
        initialItems: [
          _item('a', 'Shirt', ClothingCategory.tops),
          _item('b', 'Sweater', ClothingCategory.tops),
          _item('c', 'Trousers', ClothingCategory.bottoms),
          _item('d', 'Coat', ClothingCategory.outerwear),
          _item('e', 'Boots', ClothingCategory.shoes),
          _item('f', 'Hat', ClothingCategory.accessories),
        ],
      ),
    );

    _expectTotal(6);
    const expected = {
      ClothingCategory.tops: 2,
      ClothingCategory.bottoms: 1,
      ClothingCategory.dresses: 0,
      ClothingCategory.outerwear: 1,
      ClothingCategory.shoes: 1,
      ClothingCategory.accessories: 1,
    };
    for (final category in ClothingCategory.values) {
      final card = find.byKey(ValueKey(category));
      expect(_within(card, find.text(category.label)), findsOneWidget);
      expect(_within(card, find.text('${expected[category]}')), findsOneWidget);
    }
  });

  testWidgets(
    'recent cards show only the four latest items in insertion order',
    (tester) async {
      const photo = 'android/app/src/main/res/mipmap-mdpi/ic_launcher.png';
      final older = _item('99', 'Old coat', ClothingCategory.outerwear);
      final newest = _item(
        '3',
        'New boots',
        ClothingCategory.shoes,
        photo: photo,
      );
      final repository = InMemoryWardrobeRepository(
        initialItems: [
          older,
          _item('4', 'Trousers', ClothingCategory.bottoms),
          _item('10', 'Dress', ClothingCategory.dresses),
          _item('1', 'T-shirt', ClothingCategory.tops),
          newest,
        ],
      );
      await repository.update(
        _item(older.id, 'Edited old coat', ClothingCategory.outerwear),
      );
      await _start(tester, repository);

      expect(_homeText('Recently added'), findsOneWidget);
      expect(_homeText('Edited old coat'), findsNothing);
      final positions = [
        for (final id in ['3', '1', '10', '4'])
          tester.getTopLeft(find.byKey(ValueKey(id))).dy,
      ];
      expect(positions, orderedEquals([...positions]..sort()));
      expect(positions.toSet(), hasLength(4));
      final newestCard = find.byKey(ValueKey(newest.id));
      expect(_within(newestCard, find.text('Shoes')), findsOneWidget);
      final image = tester.widget<ClothingImage>(
        _within(newestCard, find.byType(ClothingImage)),
      );
      expect(image.reference, photo);
      expect(image.label, 'Photo of New boots');
    },
  );

  testWidgets('View all switches to Wardrobe with the same loaded items', (
    tester,
  ) async {
    final repository = _TrackingRepository(
      initialItems: [_item('1', 'Shirt', ClothingCategory.tops)],
    );
    await _start(tester, repository);

    await _tap(tester, _homeText('View all'));

    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
    expect(find.text('Your digital wardrobe'), findsOneWidget);
    expect(find.text('Shirt'), findsOneWidget);
    expect(repository.reads, 1);
  });

  testWidgets(
    'Add clothing opens the existing form with the shared repository',
    (tester) async {
      final repository = InMemoryWardrobeRepository();
      await _start(tester, repository);
      await _tap(tester, _homeText('Add clothing'));

      final form = tester.widget<ClothingFormScreen>(
        find.byType(ClothingFormScreen),
      );
      expect(form.repository, same(repository));
      expect(form.item, isNull);
      expect(find.text('Save clothing'), findsOneWidget);
    },
  );

  testWidgets('a recent card opens the existing clothing detail screen', (
    tester,
  ) async {
    final garment = _item('42', 'Rain jacket', ClothingCategory.outerwear);
    final repository = InMemoryWardrobeRepository(initialItems: [garment]);
    await _start(tester, repository);
    await _tap(tester, _homeText(garment.name));

    final details = tester.widget<ClothingDetailScreen>(
      find.byType(ClothingDetailScreen),
    );
    expect(details.repository, same(repository));
    expect(details.item.id, garment.id);
    expect(find.text('Category: Outerwear'), findsOneWidget);
  });

  testWidgets('Home refreshes after adding, editing and deleting across tabs', (
    tester,
  ) async {
    await _start(tester, InMemoryWardrobeRepository());
    await _tap(tester, _homeText('Add clothing'));
    await _enter(tester, 'Name', 'New shirt');
    await _choose(tester, 'Category', 'Tops');
    await _enter(tester, 'Color', 'Blue');
    await _choose(tester, 'Season', 'All seasons');
    await _tap(tester, find.text('Save clothing'));
    _expectTotal(1);
    expect(_homeText('New shirt'), findsOneWidget);

    await _tap(tester, _homeText('View all'));
    await _tap(tester, find.text('New shirt'));
    await _tap(tester, find.text('Edit clothing'));
    await _enter(tester, 'Name', 'Updated shirt');
    await _choose(tester, 'Category', 'Outerwear');
    await _tap(tester, find.text('Save clothing'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, _within(find.byType(NavigationBar), find.text('Home')));

    _expectTotal(1);
    expect(_homeText('New shirt'), findsNothing);
    expect(_homeText('Updated shirt'), findsOneWidget);
    expect(
      _within(
        find.byKey(const ValueKey(ClothingCategory.tops)),
        find.text('0'),
      ),
      findsOneWidget,
    );
    expect(
      _within(
        find.byKey(const ValueKey(ClothingCategory.outerwear)),
        find.text('1'),
      ),
      findsOneWidget,
    );

    await _tap(tester, _homeText('Updated shirt'));
    await _tap(tester, find.text('Delete clothing'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    _expectTotal(0);
    expect(_homeText('Recently added'), findsNothing);
    await _tap(tester, _homeText('View all'));
    expect(find.text('Your wardrobe is empty'), findsOneWidget);
  });

  testWidgets('Home shows loading and retries a wardrobe read after failure', (
    tester,
  ) async {
    final pending = Completer<List<ClothingItem>>();
    final repository = _TrackingRepository(
      initialItems: [_item('1', 'Boots', ClothingCategory.shoes)],
    )..nextRead = pending.future;
    await tester.pumpWidget(WardrobeApp(wardrobeRepository: repository));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_homeText('Your wardrobe is empty'), findsNothing);
    pending.completeError(StateError('Storage unavailable'));
    await tester.pumpAndSettle();

    expect(_homeText('Could not load your wardrobe.'), findsOneWidget);
    expect(_homeText('Total clothing items'), findsNothing);
    await _tap(tester, _homeText('Retry'));
    _expectTotal(1);
    expect(_homeText('Boots'), findsOneWidget);
    expect(repository.reads, 2);
  });

  testWidgets(
    'populated Home remains scrollable on a small screen at 3x text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      const name = 'Long name for a newly added lightweight rain jacket';
      await _start(
        tester,
        InMemoryWardrobeRepository(
          initialItems: [_item('1', name, ClothingCategory.outerwear)],
        ),
      );

      final card = find.byKey(const ValueKey('1'));
      await _tap(tester, _within(card, find.byType(InkWell)));
      expect(find.byType(ClothingDetailScreen), findsOneWidget);
      expect(find.text(name), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
