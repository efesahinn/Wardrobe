import 'dart:io';

import 'package:sqflite/sqflite.dart' as sqflite;

Future<sqflite.Database> openWardrobeDatabase({
  sqflite.DatabaseFactory? factory,
  String? path,
}) async {
  final databasePath =
      path ??
      '${await sqflite.getDatabasesPath()}${Platform.pathSeparator}wardrobe.db';
  return (factory ?? sqflite.databaseFactory).openDatabase(
    databasePath,
    options: sqflite.OpenDatabaseOptions(
      version: 3,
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
            image_reference TEXT,
            source_id TEXT UNIQUE
          )
        ''');
        await _createOutfitTable(database);
      },
      onUpgrade: (database, oldVersion, _) async {
        if (oldVersion < 2) await _createOutfitTable(database);
        if (oldVersion < 3) {
          await database.execute(
            'ALTER TABLE clothing_items ADD COLUMN source_id TEXT',
          );
          await database.execute(
            'CREATE UNIQUE INDEX clothing_source_id_unique ON clothing_items(source_id)',
          );
        }
      },
    ),
  );
}

Future<void> _createOutfitTable(sqflite.Database database) async {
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
  await database.execute('''
    CREATE UNIQUE INDEX favorite_outfit_unique
    ON outfit_entries(signature) WHERE kind = 'favorite'
  ''');
}
