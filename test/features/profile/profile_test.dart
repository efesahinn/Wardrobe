import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/profile/data/file_profile_store.dart';
import 'package:wardrobe_plus/features/profile/domain/profile_preferences.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

class _MemoryProfileStore implements ProfileStore {
  ProfilePreferences preferences = const ProfilePreferences();
  @override
  Future<ProfilePreferences> load() async => preferences;
  @override
  Future<void> save(ProfilePreferences value) async {
    preferences = value;
  }
}

void main() {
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
