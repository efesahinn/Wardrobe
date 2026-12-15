import '../../wardrobe/domain/clothing_item.dart';
import '../../weather/domain/weather.dart';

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

/// Deterministic, local recommendations; no network or image inference.
class OutfitEngine {
  const OutfitEngine();

  List<OutfitRecommendation> recommend({
    required List<ClothingItem> wardrobe,
    required OutfitOccasion occasion,
    required ClothingSeason season,
    CurrentWeather? weather,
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

    final needsOuterwear = weather == null
        ? season == ClothingSeason.autumn || season == ClothingSeason.winter
        : weather.temperatureC < 18 ||
              weather.precipitationMm > 0.2 ||
              weather.weatherCode >= 51;
    final outerwear = byCategory[ClothingCategory.outerwear] ?? [];
    final candidates = <OutfitRecommendation>[];
    for (final base in bases) {
      final pieces = [...base];
      if (needsOuterwear && outerwear.isNotEmpty) {
        final sorted = [...outerwear]
          ..sort((a, b) {
            final difference =
                _itemScore(b, occasion, season, weather) -
                _itemScore(a, occasion, season, weather);
            return difference != 0 ? difference : a.id.compareTo(b.id);
          });
        pieces.add(sorted.first);
      }
      var score = 0;
      for (final item in pieces) {
        score += _itemScore(item, occasion, season, weather);
      }
      for (var i = 0; i < pieces.length; i++) {
        for (var j = i + 1; j < pieces.length; j++) {
          score += _colorScore(pieces[i].color, pieces[j].color);
        }
      }
      if (needsOuterwear &&
          pieces.any((item) => item.category == ClothingCategory.outerwear)) {
        score += 3;
      }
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

  String _key(OutfitRecommendation outfit) =>
      (outfit.items.map((item) => item.id).toList()..sort()).join('|');

  int _itemScore(
    ClothingItem item,
    OutfitOccasion occasion,
    ClothingSeason season,
    CurrentWeather? weather,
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
      score += 5;
    } else if (OutfitOccasion.values.any(
      (other) => other != occasion && style.contains(other.name),
    )) {
      score -= 2;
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
