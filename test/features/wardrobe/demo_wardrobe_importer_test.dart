import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/sqlite_outfit_journal.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/wardrobe/data/demo_wardrobe_importer.dart';
import 'package:wardrobe_plus/features/wardrobe/data/managed_photo_store.dart';
import 'package:wardrobe_plus/features/wardrobe/data/sqlite_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

class _FailOnceRepository extends SqliteWardrobeRepository {
  _FailOnceRepository({
    required super.databaseFactory,
    required super.databasePath,
    required super.photoStore,
  });

  bool fail = true;

  @override
  Future<ClothingItem> create({
    required String name,
    required ClothingCategory category,
    required String color,
    required ClothingSeason season,
    String? size,
    String? subcategory,
    String? style,
    String? imageReference,
    String? sourceId,
  }) {
    if (fail && sourceId == 'demo:demo_07') {
      fail = false;
      throw StateError('Simulated save failure');
    }
    return super.create(
      name: name,
      category: category,
      color: color,
      season: season,
      size: size,
      subcategory: subcategory,
      style: style,
      imageReference: imageReference,
      sourceId: sourceId,
    );
  }
}

class _JsonAssetBundle extends CachingAssetBundle {
  _JsonAssetBundle(this.json);
  final String json;

  @override
  Future<String> loadString(String key, {bool cache = true}) async => json;

  @override
  Future<ByteData> load(String key) => rootBundle.load(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late Directory temporary;
  late String databasePath;
  late ManagedPhotoStore photos;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('wardrobe-demo-test-');
    databasePath = '${temporary.path}${Platform.pathSeparator}wardrobe.sqlite';
    photos = ManagedPhotoStore(
      directoryProvider: () async =>
          Directory('${temporary.path}${Platform.pathSeparator}managed'),
    );
  });

  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  SqliteWardrobeRepository repository() => SqliteWardrobeRepository(
    databaseFactory: databaseFactoryFfi,
    databasePath: databasePath,
    photoStore: photos,
  );

  DemoWardrobeImporter importer(SqliteWardrobeRepository repo) =>
      DemoWardrobeImporter(
        repository: repo,
        temporaryDirectory: () async => temporary,
      );

  test(
    'imports 20 items once, survives restart and preserves user data',
    () async {
      final repo = repository();
      final personal = await repo.create(
        name: 'My blue shirt',
        category: ClothingCategory.tops,
        color: 'Blue',
        season: ClothingSeason.allSeasons,
      );
      final journal = SqliteOutfitJournal(
        databaseFactory: databaseFactoryFfi,
        databasePath: databasePath,
      );
      await journal.saveFavorite(OutfitOccasion.casual, [personal]);
      await journal.logWear(OutfitOccasion.casual, [personal], 'personal-wear');

      final first = await importer(repo).import();
      expect(first.imported, 20);
      expect(first.skipped, 0);
      expect(first.failures, isEmpty);
      final items = await repo.getAll();
      expect(items.length, 21);
      expect(items.first.name, 'My blue shirt');
      final demo = items.where((item) => item.sourceId != null).toList();
      expect(demo.map((item) => item.sourceId).toSet().length, 20);
      expect(demo.first.name, 'White T-Shirt');
      expect(demo.first.category, ClothingCategory.tops);
      expect(demo.first.color, 'White');
      expect(demo.first.subcategory, 'White T-Shirt');
      expect(await File(demo.first.imageReference!).exists(), isTrue);
      await repo.update(
        ClothingItem(
          id: demo.first.id,
          name: 'My edited demo shirt',
          category: demo.first.category,
          color: demo.first.color,
          subcategory: demo.first.subcategory,
          season: demo.first.season,
          imageReference: demo.first.imageReference,
        ),
      );
      expect((await journal.favorites()).length, 1);
      expect((await journal.history()).length, 1);
      await repo.close();
      await journal.close();

      final restarted = repository();
      final second = await importer(restarted).import();
      expect(second.imported, 0);
      expect(second.skipped, 20);
      expect(second.failures, isEmpty);
      expect((await restarted.getAll()).length, 21);
      expect(
        (await restarted.getById(demo.first.id))!.name,
        'My edited demo shirt',
      );
      final reopenedJournal = SqliteOutfitJournal(
        databaseFactory: databaseFactoryFfi,
        databasePath: databasePath,
      );
      expect((await reopenedJournal.favorites()).length, 1);
      expect((await reopenedJournal.history()).length, 1);
      await reopenedJournal.close();
      await restarted.close();
    },
  );

  test('partial failure retries only the missing item', () async {
    final repo = _FailOnceRepository(
      databaseFactory: databaseFactoryFfi,
      databasePath: databasePath,
      photoStore: photos,
    );
    final first = await importer(repo).import();
    expect(first.imported, 19);
    expect(first.failures, hasLength(1));
    expect(first.failures.single, contains('Item 7'));
    expect((await repo.getAll()).length, 19);
    await repo.close();

    final restarted = repository();
    final second = await importer(restarted).import();
    expect(second.imported, 1);
    expect(second.skipped, 19);
    expect(second.failures, isEmpty);
    final items = await restarted.getAll();
    expect(items.length, 20);
    expect(
      items.where((item) => item.sourceId == 'demo:demo_07'),
      hasLength(1),
    );
    await restarted.close();
  });

  test(
    'invalid category and missing image are reported without saving',
    () async {
      final repo = repository();
      final bundle = _JsonAssetBundle('''[
      {"id":"demo_01","name":"White Shirt","category":"unknown","subcategory":"Shirt","color":"White","image":"01_white_t_shirt.png"},
      {"id":"demo_02","name":"Blue Shirt","category":"tops","subcategory":"Shirt","color":"Blue","image":"missing.png"}
    ]''');
      final result = await DemoWardrobeImporter(
        repository: repo,
        assets: bundle,
        temporaryDirectory: () async => temporary,
      ).import();
      expect(result.imported, 0);
      expect(result.failures, hasLength(2));
      expect(await repo.getAll(), isEmpty);
      await repo.close();
    },
  );

  test(
    'upgrades an existing version 2 wardrobe without losing clothing',
    () async {
      final legacy = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (database, _) async {
            await database.execute('''
            CREATE TABLE clothing_items (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              category TEXT NOT NULL,
              color TEXT NOT NULL,
              season TEXT NOT NULL,
              size TEXT,
              subcategory TEXT,
              style TEXT,
              image_reference TEXT
            )
          ''');
            await database.execute('''
            CREATE TABLE outfit_entries (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              kind TEXT NOT NULL,
              occasion TEXT NOT NULL,
              created_at TEXT NOT NULL,
              items_json TEXT NOT NULL,
              signature TEXT,
              submission_key TEXT UNIQUE
            )
          ''');
          },
        ),
      );
      await legacy.insert('clothing_items', {
        'name': 'Existing coat',
        'category': 'outerwear',
        'color': 'Navy',
        'season': 'winter',
      });
      await legacy.close();

      final repo = repository();
      final result = await importer(repo).import();
      expect(result.imported, 20);
      expect(result.failures, isEmpty);
      final items = await repo.getAll();
      expect(items, hasLength(21));
      expect(items.first.name, 'Existing coat');
      expect(items.first.sourceId, isNull);
      await repo.close();
    },
  );
}
