import '../domain/clothing_item.dart';
import '../domain/clothing_metadata.dart';
import '../domain/wardrobe_repository.dart';

class InMemoryWardrobeRepository implements WardrobeRepository {
  InMemoryWardrobeRepository({Iterable<ClothingItem> initialItems = const []}) {
    for (final item in initialItems) {
      if (_items.containsKey(item.id)) {
        throw ArgumentError('Duplicate clothing ID.');
      }
      _items[item.id] = ClothingMetadataRules.validateItem(item);
    }
  }

  factory InMemoryWardrobeRepository.seeded() => InMemoryWardrobeRepository(
    initialItems: const [
      ClothingItem(
        id: 'sample-1',
        name: 'White cotton shirt',
        category: ClothingCategory.tops,
        color: 'White',
        season: ClothingSeason.allSeasons,
      ),
      ClothingItem(
        id: 'sample-2',
        name: 'Indigo jeans',
        category: ClothingCategory.bottoms,
        color: 'Indigo',
        season: ClothingSeason.allSeasons,
      ),
      ClothingItem(
        id: 'sample-3',
        name: 'Olive rain jacket',
        category: ClothingCategory.outerwear,
        color: 'Olive',
        season: ClothingSeason.autumn,
      ),
    ],
  );

  final Map<String, ClothingItem> _items = {};
  int _nextId = 0;

  @override
  Future<List<ClothingItem>> getAll() async => List.unmodifiable(_items.values);

  @override
  Future<ClothingItem?> getById(String id) async => _items[id];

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
    if (sourceId != null &&
        _items.values.any((item) => item.sourceId == sourceId)) {
      throw StateError('Demo clothing item already exists.');
    }
    String id;
    do {
      id = 'clothing-${++_nextId}';
    } while (_items.containsKey(id));
    final item = ClothingMetadataRules.validateItem(
      ClothingItem(
        id: id,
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
    _items[id] = item;
    return item;
  }

  @override
  Future<void> update(ClothingItem item) async {
    if (!_items.containsKey(item.id)) {
      throw StateError('Clothing item not found.');
    }
    final previous = _items[item.id]!;
    _items[item.id] = ClothingMetadataRules.validateItem(
      ClothingItem(
        id: item.id,
        name: item.name,
        category: item.category,
        color: item.color,
        season: item.season,
        size: item.size,
        subcategory: item.subcategory,
        style: item.style,
        imageReference: item.imageReference,
        sourceId: previous.sourceId,
      ),
    );
  }

  @override
  Future<void> delete(String id) async {
    if (_items.remove(id) == null) throw StateError('Clothing item not found.');
  }
}
