import '../../wardrobe/domain/clothing_item.dart';
import '../domain/outfit_engine.dart';
import '../domain/outfit_journal.dart';

class InMemoryOutfitJournal implements OutfitJournal {
  final _favorites = <OutfitEntry>[];
  final _history = <OutfitEntry>[];
  final _keys = <String>{};
  final _wearKeys = <int, String>{};
  int _nextId = 1;

  OutfitEntry _entry(OutfitOccasion occasion, List<ClothingItem> items) =>
      OutfitEntry(
        id: _nextId++,
        occasion: occasion,
        createdAt: DateTime.now(),
        pieces: List.unmodifiable(
          items.map((item) => OutfitPiece(item.id, item.name)),
        ),
      );

  @override
  Future<bool> saveFavorite(
    OutfitOccasion occasion,
    List<ClothingItem> items,
  ) async {
    final ids = items.map((item) => item.id).toSet();
    if (_favorites.any(
      (entry) =>
          entry.occasion == occasion &&
          entry.pieces.map((piece) => piece.id).toSet().containsAll(ids) &&
          entry.pieces.length == ids.length,
    )) {
      return false;
    }
    _favorites.add(_entry(occasion, items));
    return true;
  }

  @override
  Future<void> removeFavorite(int id) async =>
      _favorites.removeWhere((entry) => entry.id == id);

  @override
  Future<List<OutfitEntry>> favorites() async =>
      List.unmodifiable(_favorites.reversed);

  @override
  Future<bool> logWear(
    OutfitOccasion occasion,
    List<ClothingItem> items,
    String submissionKey,
  ) async {
    if (!_keys.add(submissionKey)) return false;
    final entry = _entry(occasion, items);
    _history.add(entry);
    _wearKeys[entry.id] = submissionKey;
    return true;
  }

  @override
  Future<List<OutfitEntry>> history() async =>
      List.unmodifiable(_history.reversed);

  @override
  Future<void> removeWear(int id) async {
    _history.removeWhere((entry) => entry.id == id);
    final key = _wearKeys.remove(id);
    if (key != null) _keys.remove(key);
  }
}
