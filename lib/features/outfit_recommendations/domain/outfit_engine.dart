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
    final outerwearOptions = needsOuterwear && outerwear.isNotEmpty
        ? ([...outerwear]..sort((a, b) {
                final difference =
                    _itemScore(b, occasion, season, weather, preferredStyles) -
                    _itemScore(a, occasion, season, weather, preferredStyles);
                return difference != 0 ? difference : a.id.compareTo(b.id);
              }))
              .take(6)
              .toList()
        : <ClothingItem>[];
    final normalized = _normalizeAll(wardrobe);
    final baseCandidates = <OutfitRecommendation>[];
    for (final base in bases) {
      if (!_isStructurallyValid(base, season, weather)) continue;
      baseCandidates.add(
        OutfitRecommendation(
          base,
          _scorePieces(
            base,
            occasion,
            season,
            weather,
            preferredStyles,
            normalized,
            diagnostics,
          ),
          weather != null,
        ),
      );
    }
    if (baseCandidates.isEmpty) return [];
    baseCandidates.sort(_compareOutfits);
    final candidates = <OutfitRecommendation>[];
    if (outerwearOptions.isEmpty) {
      candidates.addAll(baseCandidates);
    } else {
      // Limit full four-piece model evaluations while allowing different coats
      // to compete for each strong base outfit.
      for (final base in baseCandidates.take(300)) {
        for (final coat in outerwearOptions) {
          final pieces = [...base.items, coat];
          if (!_isStructurallyValid(pieces, season, weather)) continue;
          candidates.add(
            OutfitRecommendation(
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
            ),
          );
        }
      }
    }
    if (candidates.isEmpty) return [];
    candidates.sort(_compareOutfits);
    return List.unmodifiable(_rerank(candidates));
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
    score += _structuralScore(pieces, season, weather);
    return score;
  }

  int _compareOutfits(OutfitRecommendation a, OutfitRecommendation b) {
    final difference = b.score.compareTo(a.score);
    return difference != 0 ? difference : _key(a).compareTo(_key(b));
  }

  String _description(ClothingItem item) =>
      '${item.subcategory ?? ''} ${item.name}'.toLowerCase();

  bool _has(ClothingItem item, List<String> terms) =>
      terms.any(_description(item).contains);

  bool _isStructurallyValid(
    List<ClothingItem> pieces,
    ClothingSeason season,
    CurrentWeather? weather,
  ) {
    final shorts = pieces.any(
      (item) =>
          item.category == ClothingCategory.bottoms && _has(item, ['shorts']),
    );
    if (!shorts) return true;
    final cold = weather?.temperatureC != null
        ? weather!.temperatureC < 15
        : season == ClothingSeason.winter;
    return !pieces.any(
      (item) =>
          (cold &&
              item.category == ClothingCategory.tops &&
              _has(item, [
                'knit sweater',
                'wool sweater',
                'hoodie',
                'sweatshirt',
              ])) ||
          (item.category == ClothingCategory.outerwear &&
              _has(item, ['puffer', 'wool coat', 'heavy coat'])),
    );
  }

  int _structuralScore(
    List<ClothingItem> pieces,
    ClothingSeason season,
    CurrentWeather? weather,
  ) {
    final cold = weather?.temperatureC != null
        ? weather!.temperatureC < 18
        : season == ClothingSeason.winter;
    final shorts = pieces.any(
      (item) =>
          item.category == ClothingCategory.bottoms && _has(item, ['shorts']),
    );
    final heavyTop = pieces.any(
      (item) =>
          item.category == ClothingCategory.tops &&
          _has(item, ['knit sweater', 'wool sweater', 'hoodie', 'sweatshirt']),
    );
    final heavyCoat = pieces.any(
      (item) =>
          item.category == ClothingCategory.outerwear &&
          _has(item, ['puffer', 'wool coat', 'heavy coat']),
    );
    var score = 0;
    if (shorts && heavyTop && cold) score -= 45;
    if (shorts && heavyCoat) score -= 50;
    if (shorts && cold) score -= 30;
    if (pieces.any((item) => item.season == ClothingSeason.summer) &&
        pieces.any((item) => item.season == ClothingSeason.winter)) {
      score -= 22;
    }
    if (weather != null && weather.temperatureC >= 25 && heavyCoat) {
      score -= 35;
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

  /// Keep the best outfit first, then prefer strong alternatives with fewer
  /// shared garments. The quality window prevents diversity from rescuing a
  /// substantially worse candidate.
  List<OutfitRecommendation> _rerank(List<OutfitRecommendation> sorted) {
    if (sorted.isEmpty) return const [];
    final best = sorted.first.score;
    final window = (best.abs() * 0.25).clamp(18.0, 45.0).toDouble();
    final pool = sorted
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
        final repeatedShoes = selected.any(
          (chosen) => chosen.items.any(
            (item) =>
                item.category == ClothingCategory.shoes &&
                ids.contains(item.id),
          ),
        );
        final repeatedTop = selected.any(
          (chosen) => chosen.items.any(
            (item) =>
                item.category == ClothingCategory.tops && ids.contains(item.id),
          ),
        );
        final repeatedOuterwear = selected.any(
          (chosen) => chosen.items.any(
            (item) =>
                item.category == ClothingCategory.outerwear &&
                ids.contains(item.id),
          ),
        );
        final palette = candidate.items
            .map((item) => item.color.toLowerCase())
            .toSet();
        final paletteSimilarity = selected
            .map((chosen) {
              final colors = chosen.items
                  .map((item) => item.color.toLowerCase())
                  .toSet();
              return palette.intersection(colors).length /
                  palette.union(colors).length;
            })
            .reduce((a, b) => a > b ? a : b);
        final subtypes = candidate.items
            .map(
              (item) =>
                  '${item.category.name}:${(item.subcategory ?? item.name).toLowerCase()}',
            )
            .toSet();
        final subtypeSimilarity = selected
            .map((chosen) {
              final other = chosen.items
                  .map(
                    (item) =>
                        '${item.category.name}:${(item.subcategory ?? item.name).toLowerCase()}',
                  )
                  .toSet();
              return subtypes.intersection(other).length /
                  subtypes.union(other).length;
            })
            .reduce((a, b) => a > b ? a : b);
        final styles = candidate.items
            .map((item) => item.style?.toLowerCase())
            .whereType<String>()
            .toSet();
        final styleSimilarity = styles.isEmpty
            ? 0.0
            : selected
                  .map((chosen) {
                    final other = chosen.items
                        .map((item) => item.style?.toLowerCase())
                        .whereType<String>()
                        .toSet();
                    return other.isEmpty
                        ? 0.0
                        : styles.intersection(other).length /
                              styles.union(other).length;
                  })
                  .reduce((a, b) => a > b ? a : b);
        final value =
            1 -
            0.6 * (best - candidate.score) / window -
            0.7 * overlap -
            (repeatedTop ? 0.35 : 0) -
            (repeatedShoes ? 0.2 : 0) -
            (repeatedOuterwear ? 0.22 : 0) -
            0.12 * paletteSimilarity -
            0.12 * subtypeSimilarity -
            0.06 * styleSimilarity;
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
    final subtype = _description(item);
    final athletic = _has(item, [
      'athletic',
      'running',
      'gym',
      'sweatpants',
      'joggers',
      'tank top',
      'hiking',
    ]);
    final hoodie = _has(item, ['hoodie', 'oversized t-shirt']);
    final tailored = _has(item, [
      'oxford',
      'dress shirt',
      'tailored',
      'chinos',
      'loafers',
      'dress shoes',
      'blazer',
      'chelsea boots',
    ]);
    final formal = _has(item, [
      'dress shirt',
      'tailored',
      'dress shoes',
      'leather loafers',
      'blazer',
    ]);
    switch (occasion) {
      case OutfitOccasion.business:
        if (athletic || hoodie || subtype.contains('shorts')) score -= 65;
        if (tailored) score += 20;
        if (item.category == ClothingCategory.outerwear && _has(item, ['coat']))
          score += 20;
        if (_has(item, ['knit sweater', 'cardigan'])) score += 8;
      case OutfitOccasion.formal:
        if (athletic ||
            hoodie ||
            subtype.contains('shorts') ||
            _has(item, ['sneakers', 't-shirt', 'jeans']))
          score -= 70;
        if (formal) score += 24;
        if (item.category == ClothingCategory.outerwear && _has(item, ['coat']))
          score += 16;
      case OutfitOccasion.sport:
        if (athletic) score += 24;
        if (formal) score -= 35;
      case OutfitOccasion.casual:
        if (_has(item, [
          'jeans',
          'chinos',
          't-shirt',
          'sneakers',
          'sweatshirt',
          'hoodie',
          'shirt',
        ]))
          score += 6;
        if (athletic) score -= 8;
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
