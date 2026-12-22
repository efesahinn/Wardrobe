import 'dart:convert';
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
    this.failSourceId = 'demo:demo_07',
  });

  bool fail = true;
  final String failSourceId;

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
    if (fail && sourceId == failSourceId) {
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

  DemoWardrobeImporter womenswearImporter(SqliteWardrobeRepository repo) =>
      DemoWardrobeImporter(
        repository: repo,
        collection: DemoWardrobeCollection.womenswear,
        temporaryDirectory: () async => temporary,
      );

  test(
    'women catalog has 100 distinct matching images and requested counts',
    () async {
      final catalog = jsonDecode(
        await rootBundle.loadString(
          'assets/demo_wardrobe_women/demo_items.json',
        ),
      ) as List<dynamic>;
      expect(catalog, hasLength(100));
      final ids = <String>{};
      final images = <String>{};
      final counts = <String, int>{};
      for (final raw in catalog) {
        final item = raw as Map<String, dynamic>;
        final id = item['id'] as String;
        final image = item['image'] as String;
        expect(RegExp(r'^women_\d{3}$').hasMatch(id), isTrue);
        expect(ids.add(id), isTrue);
        expect(images.add(image), isTrue);
        counts.update(
          item['category'] as String,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        expect(
          ClothingCategory.values.byName(item['category'] as String),
          isA<ClothingCategory>(),
        );
        expect(
          ClothingSeason.values.byName(item['season'] as String),
          isA<ClothingSeason>(),
        );
        final bytes = (await rootBundle.load(
          'assets/demo_wardrobe_women/$image',
        )).buffer.asUint8List();
        expect(bytes.take(8).toList(), [137, 80, 78, 71, 13, 10, 26, 10]);
      }
      expect(counts, {
        'tops': 28,
        'bottoms': 24,
        'dresses': 12,
        'outerwear': 16,
        'shoes': 16,
        'accessories': 4,
      });
      expect(catalog[5]['style'], 'Formal');
    },
  );

  test(
    'women import is optional, durable, idempotent and preserves data',
    () async {
      final repo = repository();
      final personal = await repo.create(
        name: 'Personal jacket',
        category: ClothingCategory.outerwear,
        color: 'Navy',
        season: ClothingSeason.winter,
      );
      final journal = SqliteOutfitJournal(
        databaseFactory: databaseFactoryFfi,
        databasePath: databasePath,
      );
      await journal.saveFavorite(OutfitOccasion.casual, [personal]);
      await journal.logWear(OutfitOccasion.casual, [
        personal,
      ], 'women-import-test');
      final men = await importer(repo).import();
      expect(men.imported, 88);
      final first = await womenswearImporter(repo).import();
      expect(first.imported, 100);
      expect(first.failures, isEmpty);
      final items = await repo.getAll();
      expect(items, hasLength(189));
      expect(items.first.name, 'Personal jacket');
      final woman = items.firstWhere(
        (item) => item.sourceId == 'demo:women_001',
      );
      expect(woman.name, 'Ivory Satin Blouse');
      expect(await File(woman.imageReference!).exists(), isTrue);
      final dress = items.firstWhere(
        (item) => item.sourceId == 'demo:women_007',
      );
      final shoes = items.firstWhere(
        (item) => item.sourceId == 'demo:women_011',
      );
      final dressOutfits = const OutfitEngine().recommend(
        wardrobe: [dress, shoes],
        occasion: OutfitOccasion.casual,
        season: ClothingSeason.summer,
      );
      expect(dressOutfits, isNotEmpty);
      expect(isCompleteOutfit(dressOutfits.first.items), isTrue);
      await repo.update(
        ClothingItem(
          id: woman.id,
          name: 'My edited blouse',
          category: woman.category,
          color: woman.color,
          season: woman.season,
          imageReference: woman.imageReference,
        ),
      );
      await repo.close();
      await journal.close();

      final reopened = repository();
      final second = await womenswearImporter(reopened).import();
      expect(second.imported, 0);
      expect(second.skipped, 100);
      expect(second.failures, isEmpty);
      expect(await reopened.getAll(), hasLength(189));
      expect((await reopened.getById(woman.id))!.name, 'My edited blouse');
      final savedJournal = SqliteOutfitJournal(
        databaseFactory: databaseFactoryFfi,
        databasePath: databasePath,
      );
      expect(await savedJournal.favorites(), hasLength(1));
      expect(await savedJournal.history(), hasLength(1));
      await savedJournal.close();
      await reopened.close();
    },
  );

  test('women import retries only an item that failed to save', () async {
    final repo = _FailOnceRepository(
      databaseFactory: databaseFactoryFfi,
      databasePath: databasePath,
      photoStore: photos,
      failSourceId: 'demo:women_025',
    );
    final first = await womenswearImporter(repo).import();
    expect(first.imported, 99);
    expect(first.failures, hasLength(1));
    expect(first.failures.single, contains('Item 25'));
    await repo.close();
    final reopened = repository();
    final second = await womenswearImporter(reopened).import();
    expect(second.imported, 1);
    expect(second.skipped, 99);
    expect(second.failures, isEmpty);
    expect(await reopened.getAll(), hasLength(100));
    await reopened.close();
  });

  test(
    'all 88 catalog entries have unique IDs and matching PNG assets',
    () async {
      final catalog = jsonDecode(
        await rootBundle.loadString('assets/demo_wardrobe/demo_items.json'),
      ) as List<dynamic>;
      expect(catalog, hasLength(88));
      final added = catalog.skip(20).cast<Map<String, dynamic>>();
      expect(
        {
          for (final category in [
            'tops',
            'bottoms',
            'outerwear',
            'shoes',
            'accessories',
          ])
            category: added
                .where((item) => item['category'] == category)
                .length,
        },
        {
          'tops': 22,
          'bottoms': 17,
          'outerwear': 11,
          'shoes': 12,
          'accessories': 6,
        },
      );
      final ids = <String>{};
      final images = <String>{};
      for (final raw in catalog) {
        final entry = raw as Map<String, dynamic>;
        expect(ids.add(entry['id'] as String), isTrue);
        expect(images.add(entry['image'] as String), isTrue);
        if ((entry['id'] as String).compareTo('demo_21') >= 0) {
          expect((entry['style'] as String).trim(), isNotEmpty);
          expect(
            ClothingSeason.values.byName(entry['season'] as String),
            isA<ClothingSeason>(),
          );
        }
        final bytes = (await rootBundle.load(
          'assets/demo_wardrobe/${entry['image']}',
        )).buffer.asUint8List();
        expect(bytes.take(8).toList(), [137, 80, 78, 71, 13, 10, 26, 10]);
      }
      expect(ids, isNot(contains('demo_66')));
      expect(ids, isNot(contains('demo_67')));
      expect(ids, isNot(contains('demo_73')));
      for (final image in [
        '66_gray_wool_coat.png',
        '67_brown_wool_coat.png',
        '73_black_blazer.png',
      ]) {
        expect(File('assets/demo_wardrobe/$image').existsSync(), isFalse);
      }
    },
  );

  test(
    'imports 88 items once, survives restart and preserves user data',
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
      expect(first.imported, 88);
      expect(first.skipped, 0);
      expect(first.failures, isEmpty);
      final items = await repo.getAll();
      expect(items.length, 89);
      expect(items.first.name, 'My blue shirt');
      final demo = items.where((item) => item.sourceId != null).toList();
      expect(demo.map((item) => item.sourceId).toSet().length, 88);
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
      expect(second.skipped, 88);
      expect(second.failures, isEmpty);
      expect((await restarted.getAll()).length, 89);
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
    expect(first.imported, 87);
    expect(first.failures, hasLength(1));
    expect(first.failures.single, contains('Item 7'));
    expect((await repo.getAll()).length, 87);
    await repo.close();

    final restarted = repository();
    final second = await importer(restarted).import();
    expect(second.imported, 1);
    expect(second.skipped, 87);
    expect(second.failures, isEmpty);
    final items = await restarted.getAll();
    expect(items.length, 88);
    expect(
      items.where((item) => item.sourceId == 'demo:demo_07'),
      hasLength(1),
    );
    await restarted.close();
  });

  test(
    'existing 20-item installation adds only 68 and preserves edits',
    () async {
      final repo = repository();
      final catalog = jsonDecode(
        await rootBundle.loadString('assets/demo_wardrobe/demo_items.json'),
      ) as List<dynamic>;
      expect(catalog, hasLength(88));
      final originalOnly = DemoWardrobeImporter(
        repository: repo,
        assets: _JsonAssetBundle(jsonEncode(catalog.take(20).toList())),
        temporaryDirectory: () async => temporary,
      );
      expect((await originalOnly.import()).imported, 20);
      final original = (await repo.getAll()).first;
      await repo.update(
        ClothingItem(
          id: original.id,
          sourceId: original.sourceId,
          name: 'Edited original demo',
          category: original.category,
          color: original.color,
          season: original.season,
          imageReference: original.imageReference,
        ),
      );
      final journal = SqliteOutfitJournal(
        databaseFactory: databaseFactoryFfi,
        databasePath: databasePath,
      );
      await journal.saveFavorite(OutfitOccasion.casual, [original]);
      await journal.logWear(OutfitOccasion.casual, [original], 'old-demo-wear');
      await repo.close();
      await journal.close();

      final restarted = repository();
      final result = await importer(restarted).import();
      expect(result.imported, 68);
      expect(result.skipped, 20);
      expect(result.failures, isEmpty);
      expect((await restarted.getAll()), hasLength(88));
      expect(
        (await restarted.getById(original.id))!.name,
        'Edited original demo',
      );
      final reopened = SqliteOutfitJournal(
        databaseFactory: databaseFactoryFfi,
        databasePath: databasePath,
      );
      expect(await reopened.favorites(), hasLength(1));
      expect(await reopened.history(), hasLength(1));
      await reopened.close();
      await restarted.close();
    },
  );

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
      expect(result.imported, 88);
      expect(result.failures, isEmpty);
      final items = await repo.getAll();
      expect(items, hasLength(89));
      expect(items.first.name, 'Existing coat');
      expect(items.first.sourceId, isNull);
      await repo.close();
    },
  );
}
