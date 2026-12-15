import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/favorites/presentation/screens/favorites_screen.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/in_memory_outfit_journal.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/profile/domain/profile_preferences.dart';
import 'package:wardrobe_plus/features/profile/presentation/screens/profile_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/wear_history/presentation/screens/wear_history_screen.dart';

const shirt = ClothingItem(
  id: 'shirt',
  name: 'Shirt',
  category: ClothingCategory.tops,
  color: 'Blue',
  season: ClothingSeason.allSeasons,
);
const shoes = ClothingItem(
  id: 'shoes',
  name: 'Shoes',
  category: ClothingCategory.shoes,
  color: 'Black',
  season: ClothingSeason.allSeasons,
);
const coat = ClothingItem(
  id: 'coat',
  name: 'Coat',
  category: ClothingCategory.outerwear,
  color: 'Green',
  season: ClothingSeason.allSeasons,
);

class MemoryProfileStore implements ProfileStore {
  @override
  Future<ProfilePreferences> load() async => const ProfilePreferences();
  @override
  Future<void> save(ProfilePreferences preferences) async {}
}

void main() {
  testWidgets(
    'favorites group by occasion; history groups by day and retains deleted names',
    (tester) async {
      final journal = InMemoryOutfitJournal();
      final wardrobe = InMemoryWardrobeRepository(initialItems: [shirt, shoes]);
      await journal.saveFavorite(OutfitOccasion.casual, [shirt, shoes]);
      await journal.saveFavorite(OutfitOccasion.business, [shirt, shoes]);
      await journal.logWear(OutfitOccasion.casual, [shirt, shoes], 'first');
      await journal.logWear(OutfitOccasion.business, [shirt, shoes], 'second');
      await wardrobe.delete('shirt');
      await tester.pumpWidget(
        MaterialApp(
          home: FavoritesScreen(journal: journal, wardrobe: wardrobe),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Casual'), findsOneWidget);
      expect(find.text('Business'), findsOneWidget);
      expect(find.textContaining('Shirt (removed)'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Remove favorite').first);
      await tester.pumpAndSettle();
      expect((await journal.favorites()).length, 1);

      await tester.pumpWidget(
        MaterialApp(
          home: WearHistoryScreen(journal: journal, wardrobe: wardrobe),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Casual'), findsOneWidget);
      expect(find.text('Business'), findsOneWidget);
      expect(find.textContaining('Shirt (removed)'), findsNWidgets(2));
      final date = MaterialLocalizations.of(
        tester.element(find.byType(WearHistoryScreen)),
      ).formatMediumDate(DateTime.now());
      expect(find.text(date), findsOneWidget);
    },
  );

  testWidgets('Profile shows actual weekly and monthly usage', (tester) async {
    final journal = InMemoryOutfitJournal();
    await journal.logWear(OutfitOccasion.casual, [shirt, shoes], 'once');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileScreen(
            store: MemoryProfileStore(),
            items: Future.value([shirt, shoes, coat]),
            journal: journal,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Wardrobe Insights'), findsOneWidget);
    expect(find.text('Garment wears'), findsOneWidget);
    expect(find.text('67%'), findsOneWidget);
    expect(find.text('2 of 3 garments worn this week'), findsOneWidget);
    expect(find.text('Never worn'), findsOneWidget);
    expect(find.text('Most worn'), findsNWidgets(2));
    await tester.tap(find.text('Monthly'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 3 garments worn this month'), findsOneWidget);
  });
}
