import '../../wardrobe/domain/clothing_item.dart';
import '../../weather/domain/weather.dart';
import 'compatibility_scorer.dart';
import 'learned_compatibility.dart';

enum OutfitOccasion {
  casual('Casual'),
  business('Business'),
  formal('Formal'),
  sport('Sport');

  const OutfitOccasion(this.label);
  final String label;
}

class OutfitRecommendation {
  const OutfitRecommendation(this.items, this.score, this.weatherConsidered);

  final List<ClothingItem> items;
  final int score;
  final bool weatherConsidered;
}

class SwapAlternative {
  const SwapAlternative(this.item, this.outfit);
  final ClothingItem item;
  final OutfitRecommendation outfit;
}

bool isCompleteOutfit(List<ClothingItem> items) {
  if (items.map((item) => item.id).toSet().length != items.length) {
    return false;
  }
  final categories = items.map((item) => item.category).toList();
  int count(ClothingCategory category) =>
      categories.where((value) => value == category).length;
  if (count(ClothingCategory.shoes) != 1 ||
      count(ClothingCategory.outerwear) > 1) {
    return false;
  }
  return (count(ClothingCategory.dresses) == 1 &&
          count(ClothingCategory.tops) == 0 &&
          count(ClothingCategory.bottoms) == 0) ||
      (count(ClothingCategory.dresses) == 0 &&
          count(ClothingCategory.tops) == 1 &&
          count(ClothingCategory.bottoms) == 1);
}

/// Deterministic, local recommendations; no network or image inference.
///
/// With [compatibility], the offline model replaces only the pairwise colour
/// rule; season, occasion, preferred-style, weather and outerwear terms stay
/// as they are. Without it (or when the model cannot score an outfit) the
/// engine behaves exactly as the rule-only version.
class OutfitEngine {
  const OutfitEngine({this.compatibility});

  final LearnedCompatibility? compatibility;

  List<OutfitRecommendation> recommend({
    required List<ClothingItem> wardrobe,
    required OutfitOccasion occasion,
    required ClothingSeason season,
    CurrentWeather? weather,
    Set<OutfitOccasion> preferredStyles = const {},
  }) {
    final byCategory = <ClothingCategory, List<ClothingItem>>{};
    for (final item in wardrobe) {
      byCategory.putIfAbsent(item.category, () => []).add(item);
    }
    final shoes = byCategory[ClothingCategory.shoes] ?? [];
    if (shoes.isEmpty) return [];

    final bases = <List<ClothingItem>>[];
    for (final top in byCategory[ClothingCategory.tops] ?? <ClothingItem>[]) {
      for (final bottom
          in byCategory[ClothingCategory.bottoms] ?? <ClothingItem>[]) {
        for (final shoe in shoes) {
          bases.add([top, bottom, shoe]);
        }
      }
    }
    for (final dress
        in byCategory[ClothingCategory.dresses] ?? <ClothingItem>[]) {
      for (final shoe in shoes) {
        bases.add([dress, shoe]);
      }
    }
    if (bases.isEmpty) return [];

    final needsOuterwear = _needsOuterwear(season, weather);
    final outerwear = byCategory[ClothingCategory.outerwear] ?? [];
    final normalized = _normalizeAll(wardrobe);
    final candidates = <OutfitRecommendation>[];
    for (final base in bases) {
      final pieces = [...base];
      if (needsOuterwear && outerwear.isNotEmpty) {
        final sorted = [...outerwear]
          ..sort((a, b) {
            final difference =
                _itemScore(b, occasion, season, weather, preferredStyles) -
                _itemScore(a, occasion, season, weather, preferredStyles);
            return difference != 0 ? difference : a.id.compareTo(b.id);
          });
        pieces.add(sorted.first);
      }
      final score = _scorePieces(
        pieces,
        occasion,
        season,
        weather,
        preferredStyles,
        normalized,
      );
      candidates.add(
        OutfitRecommendation(List.unmodifiable(pieces), score, weather != null),
      );
    }
    candidates.sort((a, b) {
      final difference = b.score.compareTo(a.score);
      if (difference != 0) return difference;
      return _key(a).compareTo(_key(b));
    });
    final seen = <String>{};
    return List.unmodifiable(
      candidates.where((outfit) => seen.add(_key(outfit))).take(3),
    );
  }

  /// Same-category, owned replacements; all other pieces retain their IDs.
  List<SwapAlternative> rankAlternatives({
    required OutfitRecommendation outfit,
    required ClothingItem selected,
    required List<ClothingItem> wardrobe,
    required OutfitOccasion occasion,
    required ClothingSeason season,
    CurrentWeather? weather,
    Set<OutfitOccasion> preferredStyles = const {},
  }) {
    final index = outfit.items.indexWhere((item) => item.id == selected.id);
    if (index < 0) return const [];
    final usedIds = outfit.items.map((item) => item.id).toSet();
    final normalized = _normalizeAll([...outfit.items, ...wardrobe]);
    final alternatives = <SwapAlternative>[];
    for (final item in wardrobe) {
      if (item.category != selected.category || usedIds.contains(item.id)) {
        continue;
      }
      final pieces = [...outfit.items]..[index] = item;
      final replacement = OutfitRecommendation(
        List.unmodifiable(pieces),
        _scorePieces(
          pieces,
          occasion,
          season,
          weather,
          preferredStyles,
          normalized,
        ),
        weather != null,
      );
      alternatives.add(SwapAlternative(item, replacement));
    }
    alternatives.sort((a, b) {
      final difference = b.outfit.score.compareTo(a.outfit.score);
      return difference != 0 ? difference : a.item.id.compareTo(b.item.id);
    });
    return List.unmodifiable(alternatives);
  }

  bool _needsOuterwear(ClothingSeason season, CurrentWeather? weather) =>
      weather == null
      ? season == ClothingSeason.autumn || season == ClothingSeason.winter
      : weather.temperatureC < 18 ||
            weather.precipitationMm > 0.2 ||
            weather.weatherCode >= 51;

  int _scorePieces(
    List<ClothingItem> pieces,
    OutfitOccasion occasion,
    ClothingSeason season,
    CurrentWeather? weather,
    Set<OutfitOccasion> preferredStyles,
    Map<ClothingItem, NormalizedItem>? normalized,
  ) {
    var score = 0;
    for (final item in pieces) {
      score += _itemScore(item, occasion, season, weather, preferredStyles);
    }
    final learned = _learnedPoints(pieces, normalized);
    if (learned != null) {
      score += learned;
    } else {
      for (var i = 0; i < pieces.length; i++) {
        for (var j = i + 1; j < pieces.length; j++) {
          score += _colorScore(pieces[i].color, pieces[j].color);
        }
      }
    }
    if (_needsOuterwear(season, weather) &&
        pieces.any((item) => item.category == ClothingCategory.outerwear)) {
      score += 3;
    }
    return score;
  }

  /// Normalizes each item once per ranking pass (keyed by identity, so an
  /// edited item is never served a stale entry).
  Map<ClothingItem, NormalizedItem>? _normalizeAll(List<ClothingItem> items) {
    final model = compatibility;
    if (model == null) return null;
    final normalized = Map<ClothingItem, NormalizedItem>.identity();
    try {
      for (final item in items) {
        normalized[item] ??= model.normalize(item);
      }
    } catch (_) {
      return null;
    }
    return normalized;
  }

  int? _learnedPoints(
    List<ClothingItem> pieces,
    Map<ClothingItem, NormalizedItem>? normalized,
  ) {
    final model = compatibility;
    if (model == null) return null;
    try {
      return model.points([
        for (final item in pieces) normalized?[item] ?? model.normalize(item),
      ]);
    } catch (_) {
      return null;
    }
  }

  String _key(OutfitRecommendation outfit) =>
      (outfit.items.map((item) => item.id).toList()..sort()).join('|');

  int _itemScore(
    ClothingItem item,
    OutfitOccasion occasion,
    ClothingSeason season,
    CurrentWeather? weather,
    Set<OutfitOccasion> preferredStyles,
  ) {
    var score = item.season == ClothingSeason.allSeasons
        ? 1
        : item.season == season
        ? 3
        : -2;
    final style = (item.style ?? '').toLowerCase();
    final matches = switch (occasion) {
      OutfitOccasion.casual => ['casual', 'everyday'],
      OutfitOccasion.business => ['business', 'work', 'office'],
      OutfitOccasion.formal => ['formal', 'elegant', 'dressy'],
      OutfitOccasion.sport => ['sport', 'athletic', 'active'],
    };
    if (matches.any(style.contains)) {
      score += 8;
    } else if (OutfitOccasion.values.any(
      (other) => other != occasion && style.contains(other.name),
    )) {
      score -= 5;
    }
    if (preferredStyles.any((preferred) => style.contains(preferred.name))) {
      score += 2;
    }
    if (weather != null) {
      if (weather.temperatureC >= 27 && item.season == ClothingSeason.winter) {
        score -= 5;
      }
      if (weather.temperatureC < 12 && item.season == ClothingSeason.summer) {
        score -= 5;
      }
      if (item.category == ClothingCategory.outerwear &&
          weather.temperatureC < 12) {
        score += 3;
      }
    }
    return score;
  }

  int _colorScore(String first, String second) {
    final a = first.trim().toLowerCase();
    final b = second.trim().toLowerCase();
    const neutral = {
      'black',
      'white',
      'gray',
      'grey',
      'beige',
      'navy',
      'brown',
    };
    if (a == b || neutral.contains(a) || neutral.contains(b)) return 2;
    return 0;
  }
}
