import 'dart:io';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart' as sqflite;

/// Garment image embeddings for Smart Generate v3, in their own SQLite file
/// (`smart_generate_v3_embeddings.db`). The wardrobe database is never
/// opened, migrated or written by this class.
///
/// A row is valid only for the same garment, the same photo bytes
/// (`image_sha256`) and the same encoder + preprocessing (`model_key`).
/// Rows of garments that no longer exist are purged; nothing else is touched.
class EmbeddingCache {
  /// [databaseFactory] defaults to sqflite's platform factory, resolved only
  /// when the cache is first used (tests inject `databaseFactoryFfi`).
  EmbeddingCache({sqflite.DatabaseFactory? databaseFactory, String? path})
    : _factory = databaseFactory,
      _path = path;

  static const fileName = 'smart_generate_v3_embeddings.db';

  final sqflite.DatabaseFactory? _factory;
  final String? _path;
  Future<sqflite.Database>? _database;

  Future<sqflite.Database> _open() => _database ??= () async {
    final path =
        _path ??
        '${await sqflite.getDatabasesPath()}${Platform.pathSeparator}$fileName';
    return (_factory ?? sqflite.databaseFactory).openDatabase(
      path,
      options: sqflite.OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute('''
          CREATE TABLE item_embeddings (
            item_id TEXT NOT NULL,
            model_key TEXT NOT NULL,
            image_sha256 TEXT NOT NULL,
            dim INTEGER NOT NULL,
            vector BLOB NOT NULL,
            created_at TEXT NOT NULL,
            PRIMARY KEY (item_id, model_key)
          )
        '''),
      ),
    );
  }();

  Future<Float32List?> get(
    String itemId,
    String modelKey,
    String imageSha256,
  ) async {
    final rows = await (await _open()).query(
      'item_embeddings',
      columns: ['image_sha256', 'dim', 'vector'],
      where: 'item_id = ? AND model_key = ?',
      whereArgs: [itemId, modelKey],
    );
    if (rows.isEmpty || rows.first['image_sha256'] != imageSha256) return null;
    final bytes = rows.first['vector'] as Uint8List;
    final dim = rows.first['dim'] as int;
    if (bytes.length != dim * 4) return null;
    // Copy first: a BLOB view may not be 4-byte aligned.
    return Uint8List.fromList(bytes).buffer.asFloat32List(0, dim);
  }

  Future<void> put(
    String itemId,
    String modelKey,
    String imageSha256,
    Float32List vector,
  ) async {
    final bytes = Uint8List.fromList(vector.buffer.asUint8List(
      vector.offsetInBytes,
      vector.lengthInBytes,
    ));
    await (await _open()).insert('item_embeddings', {
      'item_id': itemId,
      'model_key': modelKey,
      'image_sha256': imageSha256,
      'dim': vector.length,
      'vector': bytes,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: sqflite.ConflictAlgorithm.replace);
  }

  /// Removes embeddings of garments that are no longer in the wardrobe.
  Future<int> purgeExcept(Set<String> itemIds) async {
    final db = await _open();
    final rows = await db.query('item_embeddings', columns: ['item_id']);
    var removed = 0;
    for (final id in rows.map((r) => r['item_id'] as String).toSet()) {
      if (!itemIds.contains(id)) {
        removed += await db.delete(
          'item_embeddings',
          where: 'item_id = ?',
          whereArgs: [id],
        );
      }
    }
    return removed;
  }

  Future<int> count() async {
    final rows = await (await _open()).rawQuery(
      'SELECT COUNT(*) AS n FROM item_embeddings',
    );
    return rows.first['n'] as int;
  }

  Future<void> close() async {
    final pending = _database;
    _database = null;
    if (pending != null) await (await pending).close();
  }
}
