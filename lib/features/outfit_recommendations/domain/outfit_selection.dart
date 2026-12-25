import '../../wardrobe/domain/clothing_item.dart';
import '../../weather/domain/weather.dart';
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
  if (recent.isEmpty) return available.first;
  final best = ranked.first.score;
  final window = (best.abs() * 0.10).clamp(8.0, 16.0);
  final pool = available
      .where((outfit) => best - outfit.score <= window)
      .take(500);
  OutfitRecommendation? winner;
  var fewestShared = 1 << 30;
  var leastRecentUse = 1 << 30;
  final currentIds = recent.last.items.map((item) => item.id).toSet();
  final recentCounts = <String, int>{};
  for (final shown in recent.reversed.take(8)) {
    for (final item in shown.items) {
      recentCounts[item.id] = (recentCounts[item.id] ?? 0) + 1;
    }
  }
  for (final candidate in pool) {
    final shared = candidate.items
        .where((item) => currentIds.contains(item.id))
        .length;
    final recentUse = candidate.items.fold<int>(
      0,
      (sum, item) => sum + (recentCounts[item.id] ?? 0),
    );
    if (winner == null ||
        shared < fewestShared ||
        (shared == fewestShared && recentUse < leastRecentUse) ||
        (shared == fewestShared &&
            recentUse == leastRecentUse &&
            (candidate.score > winner.score ||
                (candidate.score == winner.score &&
                    outfitIdentity(candidate)
                            .compareTo(outfitIdentity(winner)) <
                        0)))) {
      winner = candidate;
      fewestShared = shared;
      leastRecentUse = recentUse;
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
  CurrentWeather? weather,
]) {
  return List.unmodifiable(
    wardrobe.where((item) {
      final type = '${item.subcategory ?? ''} ${item.name}'.toLowerCase();
      final style = (item.style ?? '').toLowerCase();
      final temperature = temperatureC ?? weather?.temperatureC;
      final wet =
          weather != null &&
          (weather.precipitationMm > 0.2 ||
              (weather.weatherCode >= 51 && weather.weatherCode <= 67) ||
              (weather.weatherCode >= 71 && weather.weatherCode <= 82) ||
              weather.weatherCode >= 95);
      if (((temperature != null && temperature < 20) ||
              (temperature == null && season == ClothingSeason.winter)) &&
          type.contains('shorts')) {
        return false;
      }
      if (item.category == ClothingCategory.shoes &&
          (wet || (temperature != null && temperature < 20)) &&
          (type.contains('slide') ||
              type.contains('slipper') ||
              type.contains('sandal') ||
              type.contains('flip flop') ||
              type.contains('open toe') ||
              type.contains('open-toe') ||
              type.contains('strappy'))) {
        return false;
      }
      if (temperature != null &&
          temperature < 10 &&
          item.season == ClothingSeason.summer &&
          (type.contains('linen') || type.contains('sundress'))) {
        return false;
      }
      if (item.category == ClothingCategory.outerwear &&
          temperature != null &&
          temperature >= 24 &&
          item.season == ClothingSeason.winter) {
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
            type.contains('slide') ||
            type.contains('sandal') ||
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
            type.contains('slide') ||
            type.contains('slipper') ||
            type.contains('sandal') ||
            style.contains('sport')) {
          return false;
        }
      }
      return true;
    }),
  );
}
