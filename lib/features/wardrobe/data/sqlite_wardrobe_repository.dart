import 'package:sqflite/sqflite.dart' as sqflite;

import '../domain/clothing_item.dart';
import '../domain/clothing_metadata.dart';
import '../domain/wardrobe_repository.dart';
import 'managed_photo_store.dart';
import 'wardrobe_database.dart';

class SqliteWardrobeRepository implements WardrobeRepository {
  SqliteWardrobeRepository({
    this.databaseFactory,
    this.databasePath,
    ManagedPhotoStore? photoStore,
  }) : _photoStore = photoStore ?? ManagedPhotoStore();

  static const _table = 'clothing_items';

  final sqflite.DatabaseFactory? databaseFactory;
  final String? databasePath;
  final ManagedPhotoStore _photoStore;
  Future<sqflite.Database>? _openingDatabase;

  Future<sqflite.Database> _database() async {
    final existing = _openingDatabase;
    if (existing != null) return existing;
    final opening = _openDatabase();
    _openingDatabase = opening;
    try {
      return await opening;
    } catch (_) {
      if (identical(_openingDatabase, opening)) _openingDatabase = null;
      rethrow;
    }
  }

  Future<sqflite.Database> _openDatabase() async {
    return openWardrobeDatabase(factory: databaseFactory, path: databasePath);
  }

  @override
  Future<List<ClothingItem>> getAll() async {
    final rows = await (await _database()).query(_table, orderBy: 'id ASC');
    return List.unmodifiable(rows.map(_fromRow));
  }

  @override
  Future<ClothingItem?> getById(String id) async {
    final numericId = int.tryParse(id);
    if (numericId == null) return null;
    final rows = await (await _database()).query(
      _table,
      where: 'id = ?',
      whereArgs: [numericId],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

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
  }) async {
    final normalized = ClothingMetadataRules.validateItem(
      ClothingItem(
        id: 'pending',
        name: name,
        category: category,
        color: color,
        season: season,
        size: size,
        subcategory: subcategory,
        style: style,
        imageReference: imageReference,
        sourceId: sourceId,
      ),
    );
    String? managedPhoto;
    try {
      managedPhoto = await _copyPhoto(normalized.imageReference);
      final id = await (await _database()).insert(
        _table,
        _values(normalized, imageReference: managedPhoto),
      );
      return ClothingItem(
        id: '$id',
        name: normalized.name,
        category: normalized.category,
        color: normalized.color,
        season: normalized.season,
        size: normalized.size,
        subcategory: normalized.subcategory,
        style: normalized.style,
        imageReference: managedPhoto,
        sourceId: normalized.sourceId,
      );
    } catch (_) {
      await _deletePhotoBestEffort(managedPhoto);
      rethrow;
    }
  }

  @override
  Future<void> update(ClothingItem item) async {
    final normalized = ClothingMetadataRules.validateItem(item);
    final previous = await getById(item.id);
    if (previous == null) throw StateError('Clothing item not found.');
    final imageChanged = normalized.imageReference != previous.imageReference;
    final managedPhoto = imageChanged
        ? await _copyPhoto(normalized.imageReference)
        : previous.imageReference;
    try {
      final changed = await (await _database()).update(
        _table,
        _values(
          normalized,
          imageReference: managedPhoto,
          sourceId: previous.sourceId,
        ),
        where: 'id = ?',
        whereArgs: [int.parse(item.id)],
      );
      if (changed != 1) throw StateError('Clothing item not found.');
    } catch (_) {
      if (imageChanged) await _deletePhotoBestEffort(managedPhoto);
      rethrow;
    }
    if (imageChanged) await _deletePhotoBestEffort(previous.imageReference);
  }

  @override
  Future<void> delete(String id) async {
    final previous = await getById(id);
    if (previous == null) throw StateError('Clothing item not found.');
    final deleted = await (await _database()).delete(
      _table,
      where: 'id = ?',
      whereArgs: [int.parse(id)],
    );
    if (deleted != 1) throw StateError('Clothing item not found.');
    await _deletePhotoBestEffort(previous.imageReference);
  }

  Future<void> close() async {
    final opening = _openingDatabase;
    _openingDatabase = null;
    if (opening != null) await (await opening).close();
  }

  Future<String?> _copyPhoto(String? sourcePath) async {
    if (sourcePath == null || sourcePath.trim().isEmpty) return null;
    return _photoStore.copyIntoManagedStorage(sourcePath);
  }

  Future<void> _deletePhotoBestEffort(String? path) async {
    try {
      await _photoStore.deleteIfManaged(path);
    } catch (_) {
      // Database mutations remain successful if orphan cleanup is unavailable.
    }
  }

  Map<String, Object?> _values(
    ClothingItem item, {
    required String? imageReference,
    String? sourceId,
  }) => {
    'name': item.name,
    'category': item.category.name,
    'color': item.color,
    'season': item.season.name,
    'size': item.size,
    'subcategory': item.subcategory,
    'style': item.style,
    'image_reference': imageReference,
    'source_id': sourceId ?? item.sourceId,
  };

  ClothingItem _fromRow(Map<String, Object?> row) => ClothingItem(
    id: '${row['id']}',
    name: row['name']! as String,
    category: ClothingCategory.values.byName(row['category']! as String),
    color: row['color']! as String,
    season: ClothingSeason.values.byName(row['season']! as String),
    size: row['size'] as String?,
    subcategory: row['subcategory'] as String?,
    style: row['style'] as String?,
    imageReference: row['image_reference'] as String?,
    sourceId: row['source_id'] as String?,
  );
}
