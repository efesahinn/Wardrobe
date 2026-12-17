import 'outfit_engine.dart';
import '../../wardrobe/domain/clothing_item.dart';

class OutfitPiece {
  const OutfitPiece(this.id, this.name);
  final String id;
  final String name;
}

class OutfitEntry {
  const OutfitEntry({
    required this.id,
    required this.occasion,
    required this.createdAt,
    required this.pieces,
  });
  final int id;
  final OutfitOccasion occasion;
  final DateTime createdAt;
  final List<OutfitPiece> pieces;
}

class ClothingUsage {
  const ClothingUsage(this.week, this.month);
  final Map<String, int> week;
  final Map<String, int> month;
  int get weekTotal => week.values.fold(0, (sum, count) => sum + count);
  int get monthTotal => month.values.fold(0, (sum, count) => sum + count);
}

abstract class OutfitJournal {
  Future<bool> saveFavorite(OutfitOccasion occasion, List<ClothingItem> items);
  Future<void> removeFavorite(int id);
  Future<List<OutfitEntry>> favorites();
  Future<bool> logWear(
    OutfitOccasion occasion,
    List<ClothingItem> items,
    String submissionKey,
  );
  Future<List<OutfitEntry>> history();
  Future<void> removeWear(int id);
}

ClothingUsage calculateUsage(
  List<OutfitEntry> history,
  Iterable<String> existingIds,
  DateTime now,
) {
  final today = now.toLocal();
  final weekStart = DateTime(
    today.year,
    today.month,
    today.day,
  ).subtract(Duration(days: today.weekday - 1));
  final monthStart = DateTime(today.year, today.month);
  final ids = existingIds.toSet();
  final week = <String, int>{};
  final month = <String, int>{};
  for (final entry in history) {
    final wornAt = entry.createdAt.toLocal();
    if (wornAt.isAfter(today) ||
        wornAt.isBefore(monthStart) && wornAt.isBefore(weekStart)) {
      continue;
    }
    for (final id in entry.pieces.map((piece) => piece.id).toSet()) {
      if (!ids.contains(id)) continue;
      if (!wornAt.isBefore(weekStart)) {
        week.update(id, (n) => n + 1, ifAbsent: () => 1);
      }
      if (!wornAt.isBefore(monthStart)) {
        month.update(id, (n) => n + 1, ifAbsent: () => 1);
      }
    }
  }
  return ClothingUsage(Map.unmodifiable(week), Map.unmodifiable(month));
}
