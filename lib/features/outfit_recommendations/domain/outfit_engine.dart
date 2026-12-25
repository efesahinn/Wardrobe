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

/// Optional, per-operation counters for debug diagnostics only.
class ScoringDiagnostics {
  int learned = 0;
  int rules = 0;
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
    ScoringDiagnostics? diagnostics,
    void Function(List<OutfitRecommendation> rankedCandidates)?
    onRankedCandidates,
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
    final outerwearChoices = needsOuterwear && outerwear.isNotEmpty
        ? ([...outerwear]..sort((a, b) {
                final difference =
                    _itemScore(b, occasion, season, weather, preferredStyles) -
                    _itemScore(a, occasion, season, weather, preferredStyles);
                return difference != 0 ? difference : a.id.compareTo(b.id);
              }))
              .take(5)
              .toList()
        : <ClothingItem>[];
    final normalized = _normalizeAll(wardrobe);
    final candidates = <OutfitRecommendation>[];
    for (final base in bases) {
      for (final coat
          in outerwearChoices.isEmpty
              ? <ClothingItem?>[null]
              : outerwearChoices) {
        final pieces = [...base];
        if (coat != null) pieces.add(coat);
        final score = _scorePieces(
          pieces,
          occasion,
          season,
          weather,
          preferredStyles,
          normalized,
          diagnostics,
        );
        candidates.add(
          OutfitRecommendation(
            List.unmodifiable(pieces),
            score,
            weather != null,
          ),
        );
      }
    }
    candidates.sort((a, b) {
      final difference = b.score.compareTo(a.score);
      if (difference != 0) return difference;
      return _key(a).compareTo(_key(b));
    });
    // Read-only view for the experimental v3 re-ranker; it does not change
    // what this method returns.
    onRankedCandidates?.call(List.unmodifiable(candidates));
    return List.unmodifiable(_rerank(candidates));
  }

  /// v2's diversity step applied to an already ranked candidate list (used
  /// by the experimental Smart Generate v3 re-ranker).
  List<OutfitRecommendation> diversify(List<OutfitRecommendation> ranked) =>
      List.unmodifiable(_rerank(ranked));

  /// Same-category, owned replacements; all other pieces retain their IDs.
  List<SwapAlternative> rankAlternatives({
    required OutfitRecommendation outfit,
    required ClothingItem selected,
    required List<ClothingItem> wardrobe,
    required OutfitOccasion occasion,
    required ClothingSeason season,
    CurrentWeather? weather,
    Set<OutfitOccasion> preferredStyles = const {},
    ScoringDiagnostics? diagnostics,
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
          diagnostics,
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
    ScoringDiagnostics? diagnostics,
  ) {
    var score = 0;
    for (final item in pieces) {
      score += _itemScore(item, occasion, season, weather, preferredStyles);
    }
    final learned = _learnedPoints(pieces, normalized);
    if (learned != null) {
      if (diagnostics != null) diagnostics.learned++;
      score += learned;
    } else {
      if (diagnostics != null) diagnostics.rules++;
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
    score += _stylingAdjustment(pieces, occasion);
    return score;
  }

  /// Small cross-garment hints. Missing metadata stays neutral; these never
  /// replace weather/occasion eligibility or the learned compatibility score.
  int _stylingAdjustment(List<ClothingItem> pieces, OutfitOccasion occasion) {
    ClothingItem? piece(ClothingCategory category) {
      for (final item in pieces) {
        if (item.category == category) return item;
      }
      return null;
    }

    String type(ClothingItem? item) =>
        '${item?.subcategory ?? ''} ${item?.name ?? ''}'.toLowerCase();
    bool has(String value, List<String> terms) => terms.any(value.contains);
    final top = type(piece(ClothingCategory.tops));
    final bottom = type(piece(ClothingCategory.bottoms));
    final dress = type(piece(ClothingCategory.dresses));
    final shoes = type(piece(ClothingCategory.shoes));
    final layer = type(piece(ClothingCategory.outerwear));
    final refinedShoes = has(shoes, ['loafer', 'heel', 'flat', 'ankle boot']);
    final ruggedShoes = has(shoes, ['hiking', 'trail', 'running']);
    var points = 0;
    // Styling hints are intentionally weaker than the existing occasion score.
    if (has(bottom, ['tailored', 'pinstripe']) && refinedShoes) points += 2;
    if (has(bottom, ['tailored', 'pinstripe']) && ruggedShoes) points -= 2;
    if (bottom.contains('skirt') && refinedShoes) points += 1;
    if (bottom.contains('skirt') && ruggedShoes) points -= 2;
    if (has('$dress $bottom', ['satin', 'silk']) && ruggedShoes) points -= 2;
    if (has('$top $bottom $dress', ['linen']) &&
        has(layer, ['puffer', 'wool coat'])) {
      points -= 2;
    }
    if (has(top, ['sweater', 'cardigan', 'knit']) &&
        has(bottom, ['tailored', 'trousers'])) {
      points += 1;
    }
    if (has(dress, ['evening', 'gown']) &&
        has(layer, ['rain jacket', 'utility jacket'])) {
      points -= 2;
    }
    if (occasion == OutfitOccasion.formal &&
        has(dress, ['evening', 'gown']) &&
        ruggedShoes) {
      points -= 2;
    }
    if (has(top, ['fitted', 'slim']) &&
        has(bottom, ['wide leg', 'wide-leg', 'palazzo'])) {
      points += 1;
    }
    String? colorFamily(String color) {
      final value = color.toLowerCase().trim();
      if (value.isEmpty) return null;
      const families = <String, List<String>>{
        'black': ['black'],
        'white': ['white', 'ivory', 'cream', 'ecru'],
        'grey': ['grey', 'gray', 'charcoal'],
        'beige': ['beige', 'camel', 'sand', 'tan'],
        'brown': ['brown', 'chocolate'],
        'blue': ['blue', 'navy', 'denim'],
        'green': ['green', 'sage', 'olive', 'khaki'],
        'red': ['red', 'burgundy'],
        'pink': ['pink'],
        'purple': ['purple', 'lilac'],
        'yellow': ['yellow', 'gold'],
        'orange': ['orange', 'rust'],
      };
      for (final entry in families.entries) {
        if (entry.value.any(value.contains)) return entry.key;
      }
      return null;
    }

    final colors = [
      for (final item in pieces)
        if (colorFamily(item.color) case final String family) family,
    ];
    if (colors.length >= 3) {
      const neutrals = {'black', 'white', 'grey', 'beige', 'brown'};
      final accents = colors
          .where((color) => !neutrals.contains(color))
          .toSet();
      if (accents.length >= 3) points -= 2;
      if (accents.length == 1 &&
          colors.length -
                  colors.where((color) => !neutrals.contains(color)).length >=
              2) {
        points += 1;
      }
      if (colors.toSet().length == 1) {
        const textures = [
          'denim',
          'knit',
          'leather',
          'cotton',
          'satin',
          'wool',
        ];
        final knownTextures = [
          for (final item in pieces)
            for (final texture in textures)
              if (type(item).contains(texture)) texture,
        ];
        if (knownTextures.toSet().length >= 2) points += 1;
        if (knownTextures.length >= 3 && knownTextures.toSet().length == 1) {
          points -= 1;
        }
      }
    }
    // Monochrome and oversized silhouettes are valid; neither is penalized.
    return points.clamp(-12, 12);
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

  /// Keep the best outfit first, then prefer strong alternatives with fewer
  /// shared garments. The quality window prevents diversity from rescuing a
  /// substantially worse candidate.
  List<OutfitRecommendation> _rerank(List<OutfitRecommendation> sorted) {
    if (sorted.isEmpty) return const [];
    final best = sorted.first.score;
    final window = (best.abs() * 0.15).clamp(8.0, 24.0).toDouble();
    final pool = sorted
        .take(160)
        .where((outfit) => best - outfit.score <= window)
        .toList();
    final selected = <OutfitRecommendation>[sorted.first];
    final used = <String>{_key(sorted.first)};
    while (selected.length < 3) {
      OutfitRecommendation? winner;
      var winnerValue = double.negativeInfinity;
      for (final candidate in pool) {
        final key = _key(candidate);
        if (used.contains(key)) continue;
        final ids = candidate.items.map((item) => item.id).toSet();
        final overlap = selected
            .map((chosen) {
              final chosenIds = chosen.items.map((item) => item.id).toSet();
              return ids.intersection(chosenIds).length /
                  ids.union(chosenIds).length;
            })
            .reduce((a, b) => a > b ? a : b);
        final value = 1 - (best - candidate.score) / window - 0.4 * overlap;
        if (value > winnerValue ||
            (value == winnerValue &&
                winner != null &&
                key.compareTo(_key(winner)) < 0)) {
          winner = candidate;
          winnerValue = value;
        }
      }
      if (winner == null) break;
      selected.add(winner);
      used.add(_key(winner));
    }
    // If the quality band has fewer than three outfits, fill by original
    // quality rank rather than promoting a weak outfit for diversity.
    for (final candidate in sorted) {
      if (selected.length == 3) break;
      if (used.add(_key(candidate))) selected.add(candidate);
    }
    return selected;
  }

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
