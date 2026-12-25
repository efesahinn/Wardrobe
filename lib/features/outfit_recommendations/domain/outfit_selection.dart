import '../../wardrobe/domain/clothing_item.dart';
import '../../weather/domain/weather.dart';
import 'outfit_engine.dart';

String outfitIdentity(OutfitRecommendation outfit) =>
    (outfit.items.map((item) => item.id).toList()..sort()).join('|');

/// Keep strong candidates from different bases before the visual model's
/// bounded pool. The second pass fills remaining space in quality order.
List<OutfitRecommendation> balancedCandidatePool(
  List<OutfitRecommendation> ranked, {
  int limit = 500,
}) {
  if (ranked.isEmpty || limit <= 0) return const [];
  final best = ranked.first.score;
  final floor = best - (best.abs() * 0.15).clamp(12.0, 20.0);
  final strong = ranked.takeWhile((outfit) => outfit.score >= floor).toList();
  final selected = <OutfitRecommendation>[];
  final chosen = <String>{};
  final baseUse = <String, int>{};
  final primaryUse = <String, int>{};
  final secondaryUse = <String, int>{};
  final shoeUse = <String, int>{};
  final coatUse = <String, int>{};
  String? idFor(OutfitRecommendation outfit, ClothingCategory category) {
    for (final item in outfit.items) {
      if (item.category == category) return item.id;
    }
    return null;
  }

  for (final outfit in strong) {
    if (selected.length == limit) break;
    final primary =
        idFor(outfit, ClothingCategory.tops) ??
        idFor(outfit, ClothingCategory.dresses);
    final secondary = idFor(outfit, ClothingCategory.bottoms) ?? primary;
    final shoe = idFor(outfit, ClothingCategory.shoes);
    final coat = idFor(outfit, ClothingCategory.outerwear);
    final base = '$primary|$secondary';
    if ((baseUse[base] ?? 0) >= 2 ||
        (primaryUse[primary] ?? 0) >= 16 ||
        (secondaryUse[secondary] ?? 0) >= 16 ||
        (shoeUse[shoe] ?? 0) >= 48 ||
        (coat != null && (coatUse[coat] ?? 0) >= 64)) {
      continue;
    }
    selected.add(outfit);
    chosen.add(outfitIdentity(outfit));
    baseUse[base] = (baseUse[base] ?? 0) + 1;
    if (primary != null) primaryUse[primary] = (primaryUse[primary] ?? 0) + 1;
    if (secondary != null) {
      secondaryUse[secondary] = (secondaryUse[secondary] ?? 0) + 1;
    }
    if (shoe != null) shoeUse[shoe] = (shoeUse[shoe] ?? 0) + 1;
    if (coat != null) coatUse[coat] = (coatUse[coat] ?? 0) + 1;
  }
  for (final outfit in strong) {
    if (selected.length == limit) break;
    if (chosen.add(outfitIdentity(outfit))) selected.add(outfit);
  }
  selected.sort((a, b) {
    final score = b.score.compareTo(a.score);
    return score != 0 ? score : outfitIdentity(a).compareTo(outfitIdentity(b));
  });
  return List.unmodifiable(selected);
}

String? _colorFamily(String color) {
  final value = color.toLowerCase().trim();
  if (value.isEmpty) return null;
  const families = <String, List<String>>{
    'white': ['white', 'ivory', 'cream', 'ecru', 'oatmeal'],
    'beige': ['beige', 'tan', 'camel', 'sand', 'stone'],
    'brown': ['brown', 'chocolate', 'espresso'],
    'grey': ['grey', 'gray', 'charcoal', 'silver'],
    'blue': ['blue', 'navy', 'denim', 'indigo'],
    'green': ['green', 'olive', 'sage', 'khaki'],
    'red': ['red', 'burgundy', 'rust'],
  };
  for (final entry in families.entries) {
    if (entry.value.any(value.contains)) return entry.key;
  }
  return value;
}

String? _visualType(ClothingItem item) {
  final text = '${item.subcategory ?? ''} ${item.name}'.toLowerCase();
  const types = <String, List<String>>{
    'knit': ['cardigan', 'sweater', 'turtleneck', 'knit'],
    'tee': ['t-shirt', 'baby tee', 'boxy tee'],
    'shirt': ['poplin shirt', 'oxford shirt', 'button-down'],
    'jeans': ['jeans', 'denim trousers'],
    'tailored': ['tailored trousers', 'pinstripe trousers'],
    'skirt': ['skirt'],
    'sneakers': ['sneakers', 'runner'],
    'boots': ['boots'],
    'loafers': ['loafers'],
    'coat': ['wool coat', 'long coat'],
    'jacket': ['jacket', 'blazer'],
  };
  for (final entry in types.entries) {
    if (entry.value.any(text.contains)) return entry.key;
  }
  return null;
}

double _pieceSimilarity(ClothingItem? a, ClothingItem? b) {
  if (a == null || b == null) return 0;
  if (a.id == b.id) return 1;
  var similarity = 0.0;
  final colorA = _colorFamily(a.color);
  if (colorA != null && colorA == _colorFamily(b.color)) similarity += 0.25;
  final typeA = _visualType(a);
  if (typeA != null && typeA == _visualType(b)) similarity += 0.20;
  return similarity;
}

ClothingItem? _piece(OutfitRecommendation outfit, ClothingCategory category) {
  for (final item in outfit.items) {
    if (item.category == category) return item;
  }
  return null;
}

String _baseIdentity(OutfitRecommendation outfit) =>
    (outfit.items
            .where(
              (item) =>
                  item.category == ClothingCategory.tops ||
                  item.category == ClothingCategory.bottoms ||
                  item.category == ClothingCategory.dresses,
            )
            .map((item) => item.id)
            .toList()
          ..sort())
        .join('|');

double _similarity(OutfitRecommendation a, OutfitRecommendation b) {
  final dressA = _piece(a, ClothingCategory.dresses);
  final dressB = _piece(b, ClothingCategory.dresses);
  final base = dressA != null || dressB != null
      ? 0.70 * _pieceSimilarity(dressA, dressB)
      : 0.35 *
                _pieceSimilarity(
                  _piece(a, ClothingCategory.tops),
                  _piece(b, ClothingCategory.tops),
                ) +
            0.35 *
                _pieceSimilarity(
                  _piece(a, ClothingCategory.bottoms),
                  _piece(b, ClothingCategory.bottoms),
                );
  return base +
      0.15 *
          _pieceSimilarity(
            _piece(a, ClothingCategory.shoes),
            _piece(b, ClothingCategory.shoes),
          ) +
      0.15 *
          _pieceSimilarity(
            _piece(a, ClothingCategory.outerwear),
            _piece(b, ClothingCategory.outerwear),
          );
}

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
  final pool = available.where((outfit) => best - outfit.score <= window);
  OutfitRecommendation? winner;
  var bestValue = double.negativeInfinity;
  final history = recent.reversed.take(8).toList();
  final recentBases = history.map(_baseIdentity).toSet();
  for (final candidate in pool) {
    final quality = 1 - (best - candidate.score) / window;
    final currentSimilarity = _similarity(candidate, recent.last);
    final historySimilarity = history
        .map((shown) => _similarity(candidate, shown))
        .reduce((a, b) => a > b ? a : b);
    final repeatedBase = recentBases.contains(_baseIdentity(candidate)) ? 1 : 0;
    final value =
        0.18 * quality -
        0.55 * currentSimilarity -
        0.30 * historySimilarity -
        0.25 * repeatedBase;
    if (winner == null ||
        value > bestValue ||
        (value == bestValue &&
            (candidate.score > winner.score ||
                (candidate.score == winner.score &&
                    outfitIdentity(candidate)
                            .compareTo(outfitIdentity(winner)) <
                        0)))) {
      winner = candidate;
      bestValue = value;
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
