import '../../wardrobe/domain/clothing_item.dart';
import 'outfit_engine.dart';

String outfitIdentity(OutfitRecommendation outfit) =>
    (outfit.items.map((item) => item.id).toList()..sort()).join('|');

/// Picks one strong unseen outfit. Recent suggestions affect this session only;
/// they never change the user's persisted wear history.
OutfitRecommendation? nextOutfit(
  List<OutfitRecommendation> ranked,
  List<OutfitRecommendation> recent,
) {
  if (ranked.isEmpty) return null;
  final seen = recent.map(outfitIdentity).toSet();
  final available = ranked.where(
    (outfit) => !seen.contains(outfitIdentity(outfit)),
  );
  if (available.isEmpty) return null;
  final best = ranked.first.score;
  final window = (best.abs() * 0.15).clamp(8.0, 24.0);
  final strong = available.where((outfit) => best - outfit.score <= window);
  final pool = strong.isEmpty ? available.take(24) : strong.take(160);
  OutfitRecommendation? winner;
  var winnerValue = double.negativeInfinity;
  for (final candidate in pool) {
    final ids = candidate.items.map((item) => item.id).toSet();
    final overlap = recent.isEmpty
        ? 0.0
        : recent.reversed
              .take(4)
              .map((shown) {
                final other = shown.items.map((item) => item.id).toSet();
                return ids.intersection(other).length / ids.union(other).length;
              })
              .reduce((a, b) => a > b ? a : b);
    final value = candidate.score - window * 0.6 * overlap;
    if (value > winnerValue ||
        (value == winnerValue &&
            winner != null &&
            outfitIdentity(candidate).compareTo(outfitIdentity(winner)) < 0)) {
      winner = candidate;
      winnerValue = value;
    }
  }
  return winner;
}

/// Removes clearly unsuitable pieces while keeping unknown user metadata usable.
/// Missing optional categories are fine; required categories are not filled
/// with garments known to be unsuitable.
List<ClothingItem> eligibleForOutfit(
  List<ClothingItem> wardrobe,
  OutfitOccasion occasion,
  double? temperatureC, [
  ClothingSeason? season,
]) {
  return List.unmodifiable(
    wardrobe.where((item) {
      final type = '${item.subcategory ?? ''} ${item.name}'.toLowerCase();
      final style = (item.style ?? '').toLowerCase();
      if (((temperatureC != null && temperatureC < 20) ||
              (temperatureC == null && season == ClothingSeason.winter)) &&
          type.contains('shorts')) {
        return false;
      }
      if (item.category == ClothingCategory.outerwear &&
          temperatureC != null &&
          temperatureC >= 24 &&
          item.season == ClothingSeason.winter) {
        return false;
      }
      if (temperatureC != null &&
          temperatureC < 15 &&
          (type.contains('sandals') || type.contains('flip flop'))) {
        return false;
      }
      if (occasion == OutfitOccasion.sport) {
        final structuredShirt =
            type.contains('shirt') &&
            !type.contains('t-shirt') &&
            !type.contains('sweatshirt');
        if (item.category == ClothingCategory.dresses ||
            structuredShirt ||
            type.contains('blouse') ||
            type.contains('skirt') ||
            type.contains('heels') ||
            type.contains('loafer') ||
            type.contains('blazer') ||
            type.contains('trench') ||
            type.contains('tailored') ||
            style.contains('formal') ||
            style.contains('business') ||
            style.contains('elegant')) {
          return false;
        }
      }
      if (occasion == OutfitOccasion.business ||
          occasion == OutfitOccasion.formal) {
        if (type.contains('shorts') ||
            type.contains('hoodie') ||
            type.contains('cycling') ||
            type.contains('running') ||
            style.contains('sport')) {
          return false;
        }
      }
      return true;
    }),
  );
}
