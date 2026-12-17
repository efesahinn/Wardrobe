import 'dart:convert';

import 'package:sqflite/sqflite.dart' as sqflite;

import '../../wardrobe/data/wardrobe_database.dart';
import '../../wardrobe/domain/clothing_item.dart';
import '../domain/outfit_engine.dart';
import '../domain/outfit_journal.dart';

class SqliteOutfitJournal implements OutfitJournal {
  SqliteOutfitJournal({this.databaseFactory, this.databasePath});

  final sqflite.DatabaseFactory? databaseFactory;
  final String? databasePath;
  Future<sqflite.Database>? _opening;

  Future<sqflite.Database> _database() async {
    final existing = _opening;
    if (existing != null) return existing;
    final opening = openWardrobeDatabase(
      factory: databaseFactory,
      path: databasePath,
    );
    _opening = opening;
    try {
      return await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }

  String _itemsJson(List<ClothingItem> items) => jsonEncode([
    for (final item in items) {'id': item.id, 'name': item.name},
  ]);

  String _signature(OutfitOccasion occasion, List<ClothingItem> items) =>
      '${occasion.name}:${(items.map((item) => item.id).toList()..sort()).join('|')}';

  @override
  Future<bool> saveFavorite(
    OutfitOccasion occasion,
    List<ClothingItem> items,
  ) async {
    if (items.isEmpty) throw ArgumentError('An outfit needs clothing.');
    final id = await (await _database()).insert('outfit_entries', {
      'kind': 'favorite',
      'occasion': occasion.name,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'items_json': _itemsJson(items),
      'signature': _signature(occasion, items),
    }, conflictAlgorithm: sqflite.ConflictAlgorithm.ignore);
    return id != 0;
  }

  @override
  Future<void> removeFavorite(int id) async {
    await (await _database()).delete(
      'outfit_entries',
      where: 'id = ? AND kind = ?',
      whereArgs: [id, 'favorite'],
    );
  }

  @override
  Future<List<OutfitEntry>> favorites() => _entries('favorite');

  @override
  Future<bool> logWear(
    OutfitOccasion occasion,
    List<ClothingItem> items,
    String submissionKey,
  ) async {
    if (items.isEmpty || submissionKey.isEmpty) {
      throw ArgumentError('Invalid wear record.');
    }
    final id = await (await _database()).insert('outfit_entries', {
      'kind': 'wear',
      'occasion': occasion.name,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'items_json': _itemsJson(items),
      'submission_key': submissionKey,
    }, conflictAlgorithm: sqflite.ConflictAlgorithm.ignore);
    return id != 0;
  }

  @override
  Future<List<OutfitEntry>> history() => _entries('wear');

  @override
  Future<void> removeWear(int id) async {
    await (await _database()).delete(
      'outfit_entries',
      where: 'id = ? AND kind = ?',
      whereArgs: [id, 'wear'],
    );
  }

  Future<List<OutfitEntry>> _entries(String kind) async {
    final rows = await (await _database()).query(
      'outfit_entries',
      where: 'kind = ?',
      whereArgs: [kind],
      orderBy: 'created_at DESC, id DESC',
    );
    return List.unmodifiable(
      rows.map((row) {
        final pieces = (jsonDecode(row['items_json']! as String) as List)
            .cast<Map<String, dynamic>>();
        return OutfitEntry(
          id: row['id']! as int,
          occasion: OutfitOccasion.values.byName(row['occasion']! as String),
          createdAt: DateTime.parse(row['created_at']! as String),
          pieces: List.unmodifiable(
            pieces.map(
              (piece) =>
                  OutfitPiece(piece['id'] as String, piece['name'] as String),
            ),
          ),
        );
      }),
    );
  }
}
