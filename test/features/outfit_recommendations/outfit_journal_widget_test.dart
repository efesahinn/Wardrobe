import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/favorites/presentation/screens/favorites_screen.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/in_memory_outfit_journal.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/profile/domain/profile_preferences.dart';
import 'package:wardrobe_plus/features/profile/presentation/screens/profile_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/widgets/clothing_image.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/wear_history/presentation/screens/wear_history_screen.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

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
const trousers = ClothingItem(
  id: 'trousers',
  name: 'Trousers',
  category: ClothingCategory.bottoms,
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

class _Weather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async => CurrentWeather(
    city: city,
    temperatureC: 20,
    apparentTemperatureC: 20,
    precipitationMm: 0,
    weatherCode: 1,
  );

  @override
  Future<List<WeatherCity>> searchCities(String query) async => [];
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
      expect(find.byType(ClothingImage), findsWidgets);
      await tester.tap(find.text('Saved outfit').first);
      await tester.pumpAndSettle();
      expect(find.text('Outfit Details'), findsOneWidget);
      expect(find.text('Shirt (removed)'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Use Outfit'),
            )
            .onPressed,
        isNull,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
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
      await tester.tap(find.text('Casual').first);
      await tester.pumpAndSettle();
      expect(find.text('Outfit Details'), findsOneWidget);
      expect(find.text('Delete wear record'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final date = MaterialLocalizations.of(
        tester.element(find.byType(WearHistoryScreen)),
      ).formatMediumDate(DateTime.now());
      expect(find.text(date), findsNWidgets(3));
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

  testWidgets('deleting wear record refreshes Profile insights', (
    tester,
  ) async {
    final journal = InMemoryOutfitJournal();
    final wardrobe = InMemoryWardrobeRepository(initialItems: [shirt, shoes]);
    await journal.logWear(OutfitOccasion.casual, [shirt, shoes], 'once');
    await tester.pumpWidget(
      MaterialApp(
        home: ProfileScreen(
          store: MemoryProfileStore(),
          items: Future.value([shirt, shoes]),
          journal: journal,
        ),
        routes: {
          '/wear-history': (_) =>
              WearHistoryScreen(journal: journal, wardrobe: wardrobe),
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    await tester.ensureVisible(find.text('Wear History'));
    await tester.tap(find.text('Wear History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Casual'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete wear record'));
    await tester.pumpAndSettle();
    expect((await journal.history()).length, 1);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(await journal.history(), isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('0 of 2 garments worn this week'), findsOneWidget);
  });

  testWidgets('saved favorite opens in Outfits with existing actions', (
    tester,
  ) async {
    final journal = InMemoryOutfitJournal();
    await journal.saveFavorite(OutfitOccasion.business, [
      shirt,
      trousers,
      shoes,
    ]);
    await journal.logWear(OutfitOccasion.business, [
      shirt,
      trousers,
      shoes,
    ], 'prior');
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(
          initialItems: [shirt, trousers, shoes],
        ),
        outfitJournal: journal,
        profileStore: MemoryProfileStore(),
        weatherService: _Weather(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Profile'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Favorites'));
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved outfit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use Outfit'));
    await tester.pumpAndSettle();
    expect(find.text('Saved outfit ready to edit or wear.'), findsOneWidget);
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(find.byTooltip('Saved to Favorites'), findsOneWidget);
    expect(find.text('Worn'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Worn'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('Outfits reuses a favorite returned by the named route', (
    tester,
  ) async {
    final journal = InMemoryOutfitJournal();
    final items = [shirt, trousers, shoes];
    await journal.saveFavorite(OutfitOccasion.business, items);
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(initialItems: items),
        outfitJournal: journal,
        profileStore: MemoryProfileStore(),
        weatherService: _Weather(),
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
    await tester.ensureVisible(find.text('Favorites'));
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved outfit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use Outfit'));
    await tester.pumpAndSettle();
    expect(find.text('Saved outfit ready to edit or wear.'), findsOneWidget);
    for (final item in items) {
      expect(find.byKey(ValueKey('outfit-1-${item.id}')), findsOneWidget);
    }
    expect(find.byTooltip('Saved to Favorites'), findsOneWidget);
  });

  testWidgets('deleting a wear record restores the worn action', (
    tester,
  ) async {
    final journal = InMemoryOutfitJournal();
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(
          initialItems: [shirt, trousers, shoes],
        ),
        outfitJournal: journal,
        profileStore: MemoryProfileStore(),
        weatherService: _Weather(),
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
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('I Wore This'));
    await tester.tap(find.text('I Wore This'));
    await tester.pumpAndSettle();
    expect(find.text('Worn'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Profile'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Wear History'));
    await tester.tap(find.text('Wear History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Casual'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete wear record'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Outfits'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('I Wore This'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'I Wore This'),
          )
          .onPressed,
      isNotNull,
    );
  });
}
