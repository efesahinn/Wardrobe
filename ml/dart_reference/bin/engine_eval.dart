// Scores evaluation outfits with the app's real OutfitEngine (read-only use
// of lib/; nothing in the Flutter app is modified).
//
// Usage (from ml/dart_reference):
//   dart run bin/engine_eval.dart <cases.json> <scores.json>
//
// cases.json: [{"id", "occasion", "season", "items": [{"id", "category",
//               "color", "style", "season"}]}]
// scores.json: {"<id>": <int score>}
//
// Each outfit is scored through the public Quick Swap API
// (OutfitEngine.rankAlternatives): the first piece is swapped in for a
// placeholder, so the returned score is exactly _scorePieces(pieces, ...).
import 'dart:convert';
import 'dart:io';

// ignore: avoid_relative_lib_imports
import '../../../lib/features/outfit_recommendations/domain/outfit_engine.dart';
// ignore: avoid_relative_lib_imports
import '../../../lib/features/wardrobe/domain/clothing_item.dart';

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln('usage: dart run bin/engine_eval.dart <cases.json> <scores.json>');
    exit(64);
  }
  final cases = jsonDecode(File(args[0]).readAsStringSync()) as List<dynamic>;
  const engine = OutfitEngine();
  final scores = <String, int>{};
  for (final raw in cases) {
    final entry = raw as Map<String, dynamic>;
    final occasion = OutfitOccasion.values.byName(entry['occasion'] as String);
    final season = ClothingSeason.values.byName(entry['season'] as String);
    final items = [
      for (final rawItem in entry['items'] as List<dynamic>)
        _item(rawItem as Map<String, dynamic>),
    ];
    final placeholder = ClothingItem(
      id: '__placeholder__',
      name: 'placeholder',
      category: items.first.category,
      color: 'placeholder',
      season: ClothingSeason.allSeasons,
    );
    final outfit = OutfitRecommendation(
      [placeholder, ...items.skip(1)],
      0,
      false,
    );
    final alternatives = engine.rankAlternatives(
      outfit: outfit,
      selected: placeholder,
      wardrobe: [items.first],
      occasion: occasion,
      season: season,
    );
    if (alternatives.length != 1) {
      stderr.writeln('case ${entry['id']}: expected 1 alternative');
      exit(1);
    }
    scores[entry['id'] as String] = alternatives.single.outfit.score;
  }
  File(args[1]).writeAsStringSync(jsonEncode(scores));
  stdout.writeln('scored ${scores.length} outfits with OutfitEngine');
}

ClothingItem _item(Map<String, dynamic> raw) => ClothingItem(
  id: raw['id'] as String,
  name: raw['id'] as String,
  category: ClothingCategory.values.byName(raw['category'] as String),
  color: raw['color'] as String,
  season: ClothingSeason.values.byName(raw['season'] as String),
  style: raw['style'] as String?,
);
