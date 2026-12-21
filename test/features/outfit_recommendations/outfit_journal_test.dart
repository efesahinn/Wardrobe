import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/sqlite_outfit_journal.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_journal.dart';
import 'package:wardrobe_plus/features/wardrobe/data/sqlite_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

const shirt = ClothingItem(
  id: '1',
  name: 'Blue shirt',
  category: ClothingCategory.tops,
  color: 'Blue',
  season: ClothingSeason.allSeasons,
);
const shoes = ClothingItem(
  id: '2',
  name: 'Black shoes',
  category: ClothingCategory.shoes,
  color: 'Black',
  season: ClothingSeason.allSeasons,
);

void main() {
  setUpAll(sqfliteFfiInit);

  test(
    'v1 wardrobe migrates safely; favorites and wear survive restart',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'wardrobe-journal-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}${Platform.pathSeparator}wardrobe.db';
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('''CREATE TABLE clothing_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
          category TEXT NOT NULL, color TEXT NOT NULL, season TEXT NOT NULL,
          size TEXT, subcategory TEXT, style TEXT, image_reference TEXT)''');
          },
        ),
      );
      await old.insert('clothing_items', {
        'name': 'Blue shirt',
        'category': 'tops',
        'color': 'Blue',
        'season': 'allSeasons',
      });
      await old.close();

      final journal = SqliteOutfitJournal(
        databaseFactory: databaseFactoryFfi,
        databasePath: path,
      );
      expect(
        await journal.saveFavorite(OutfitOccasion.casual, [shirt, shoes]),
        isTrue,
      );
      expect(
        await journal.saveFavorite(OutfitOccasion.casual, [shoes, shirt]),
        isFalse,
      );
      expect(
        await journal.saveFavorite(OutfitOccasion.business, [shirt, shoes]),
        isTrue,
      );
      expect(
        await journal.logWear(OutfitOccasion.casual, [shirt, shoes], 'tap-1'),
        isTrue,
      );
      expect(
        await journal.logWear(OutfitOccasion.casual, [shirt, shoes], 'tap-1'),
        isFalse,
      );
      await journal.close();

      final restarted = SqliteOutfitJournal(
        databaseFactory: databaseFactoryFfi,
        databasePath: path,
      );
      expect((await restarted.favorites()).length, 2);
      expect(
        (await restarted.history()).single.pieces.map((piece) => piece.name),
        ['Blue shirt', 'Black shoes'],
      );
      final wardrobe = SqliteWardrobeRepository(
        databaseFactory: databaseFactoryFfi,
        databasePath: path,
      );
      expect((await wardrobe.getAll()).single.name, 'Blue shirt');
      await wardrobe.delete('1');
      expect(
        (await restarted.history()).single.pieces.first.name,
        'Blue shirt',
      );
      final favoriteId = (await restarted.favorites()).first.id;
      await restarted.removeFavorite(favoriteId);
      expect((await restarted.favorites()).length, 1);
      final wearId = (await restarted.history()).single.id;
      await restarted.removeWear(wearId);
      expect(await restarted.history(), isEmpty);
      expect((await restarted.favorites()).length, 1);
      expect(
        await restarted.logWear(OutfitOccasion.casual, [shirt, shoes], 'tap-1'),
        isTrue,
      );
      await wardrobe.close();
      await restarted.close();
    },
  );

  test('usage counts current clothing by calendar week and month', () {
    final now = DateTime(2026, 12, 16, 12);
    final entries = [
      OutfitEntry(
        id: 1,
        occasion: OutfitOccasion.casual,
        createdAt: DateTime(2026, 12, 15),
        pieces: const [
          OutfitPiece('1', 'Blue shirt'),
          OutfitPiece('2', 'Black shoes'),
        ],
      ),
      OutfitEntry(
        id: 2,
        occasion: OutfitOccasion.casual,
        createdAt: DateTime(2026, 12, 5),
        pieces: const [OutfitPiece('1', 'Blue shirt')],
      ),
      OutfitEntry(
        id: 3,
        occasion: OutfitOccasion.casual,
        createdAt: DateTime(2026, 11, 30),
        pieces: const [OutfitPiece('1', 'Blue shirt')],
      ),
    ];
    final usage = calculateUsage(entries, ['1'], now);
    expect(usage.week['1'], 1);
    expect(usage.month['1'], 2);
    expect(usage.week.containsKey('2'), isFalse);
  });
}
