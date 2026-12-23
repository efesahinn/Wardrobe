import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/profile/data/file_profile_store.dart';
import 'package:wardrobe_plus/features/profile/domain/profile_preferences.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/data/demo_wardrobe_importer.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/profile/presentation/screens/profile_screen.dart';

class _MemoryProfileStore implements ProfileStore {
  ProfilePreferences preferences = const ProfilePreferences();
  @override
  Future<ProfilePreferences> load() async => preferences;
  @override
  Future<void> save(ProfilePreferences value) async {
    preferences = value;
  }
}

class _FakeDemoImporter extends DemoWardrobeImporter {
  _FakeDemoImporter() : super(repository: InMemoryWardrobeRepository());

  int calls = 0;

  @override
  Future<DemoImportResult> import() async => ++calls == 1
      ? const DemoImportResult(20, 0, [])
      : const DemoImportResult(0, 20, []);
}

void main() {
  testWidgets('Profile imports demo wardrobe and reports repeat imports', (
    tester,
  ) async {
    final repository = InMemoryWardrobeRepository();
    final importer = _FakeDemoImporter();
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileScreen(
            store: _MemoryProfileStore(),
            items: repository.getAll(),
            demoImporter: importer,
            onWardrobeChanged: () => refreshes++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import Demo Wardrobe'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('20 imported, 0 already present.'),
      findsOneWidget,
    );
    expect(refreshes, 1);
    expect(importer.calls, 1);
    await tester.tap(find.text('Import Demo Wardrobe'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('0 imported, 20 already present.'),
      findsOneWidget,
    );
    expect(refreshes, 1);
    expect(importer.calls, 2);
  });

  testWidgets('Profile offers a separate optional womenswear import', (
    tester,
  ) async {
    final men = _FakeDemoImporter();
    final women = _FakeDemoImporter();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileScreen(
            store: _MemoryProfileStore(),
            items: InMemoryWardrobeRepository().getAll(),
            demoImporter: men,
            womenswearImporter: women,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Import Demo Wardrobe'), findsOneWidget);
    expect(find.text("Import Women's Demo Wardrobe"), findsOneWidget);
    await tester.tap(find.text("Import Women's Demo Wardrobe"));
    await tester.pumpAndSettle();
    expect(women.calls, 1);
    expect(men.calls, 0);
  });

  testWidgets('saved style preferences reach local outfit ranking', (
    tester,
  ) async {
    final store = _MemoryProfileStore()
      ..preferences = const ProfilePreferences(
        styles: {OutfitOccasion.business},
      );
    final repository = InMemoryWardrobeRepository(
      initialItems: const [
        ClothingItem(
          id: 'top',
          name: 'Top',
          category: ClothingCategory.tops,
          color: 'Black',
          season: ClothingSeason.allSeasons,
        ),
        ClothingItem(
          id: 'bottom',
          name: 'Bottom',
          category: ClothingCategory.bottoms,
          color: 'Black',
          season: ClothingSeason.allSeasons,
        ),
        ClothingItem(
          id: 'shoes',
          name: 'Shoes',
          category: ClothingCategory.shoes,
          color: 'Black',
          season: ClothingSeason.allSeasons,
        ),
      ],
    );
    await tester.pumpWidget(
      WardrobeApp(wardrobeRepository: repository, profileStore: store),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Outfits'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Generate Outfits'));
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('saved style preferences for Casual'),
      findsOneWidget,
    );
  });

  test('file preferences survive a fresh store instance', () async {
    final directory = await Directory.systemTemp.createTemp(
      'wardrobe-profile-',
    );
    addTearDown(() async {
      final parent = await directory.parent.resolveSymbolicLinks();
      final tempRoot = await Directory.systemTemp.resolveSymbolicLinks();
      if (parent != tempRoot) {
        throw StateError('Unexpected profile test directory.');
      }
      await directory.delete(recursive: true);
    });
    final first = FileProfileStore(directoryProvider: () async => directory);
    expect((await first.load()).displayName, 'You');
    await first.save(
      const ProfilePreferences(
        displayName: 'Efe',
        styles: {OutfitOccasion.casual, OutfitOccasion.business},
      ),
    );
    final second = FileProfileStore(directoryProvider: () async => directory);
    final saved = await second.load();
    expect(saved.displayName, 'Efe');
    expect(saved.styles, {OutfitOccasion.casual, OutfitOccasion.business});
  });

  testWidgets(
    'profile edits name, preserves saved data, and keeps journal navigation',
    (tester) async {
      final store = _MemoryProfileStore()
        ..preferences = const ProfilePreferences(
          styles: {OutfitOccasion.business},
        );
      final repository = InMemoryWardrobeRepository(
        initialItems: const [
          ClothingItem(
            id: '1',
            name: 'Shirt',
            category: ClothingCategory.tops,
            color: 'Blue',
            season: ClothingSeason.allSeasons,
          ),
          ClothingItem(
            id: '2',
            name: 'Shoes',
            category: ClothingCategory.shoes,
            color: 'Black',
            season: ClothingSeason.allSeasons,
          ),
        ],
      );
      await tester.pumpWidget(
        WardrobeApp(wardrobeRepository: repository, profileStore: store),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Profile'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 items in your wardrobe'), findsOneWidget);
      expect(find.text('Style preferences'), findsNothing);
      expect(find.text('Business'), findsNothing);
      expect(find.text('Wardrobe Insights'), findsOneWidget);
      await tester.tap(find.byTooltip('Edit display name'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Display name'),
        'Efe',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.preferences.displayName, 'Efe');
      expect(store.preferences.styles, {OutfitOccasion.business});
      await tester.tap(find.widgetWithText(OutlinedButton, 'Favorites'));
      await tester.pumpAndSettle();
      expect(find.text('Your favorite outfits'), findsOneWidget);
    },
  );
}
