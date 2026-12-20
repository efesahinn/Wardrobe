// Reference Dart implementation of the Wardrobe+ compatibility model
// (schema "wardrobe-compat/1"). Pure Dart, no dependencies, no Flutter
// imports, so it can be copied into the app unchanged and run in an isolate.
//
// It mirrors ml/src/scorer.py operation by operation; parity is checked by
// bin/parity_check.dart against artifacts/parity_examples.json.
import 'dart:math' as math;

const supportedSchemaVersion = 'wardrobe-compat/1';
const unknownValue = 'unknown';

/// The Wardrobe+ fields the model reads. [category] is the
/// ClothingCategory enum name (tops, bottoms, dresses, outerwear, shoes,
/// accessories).
class CompatibilityItem {
  const CompatibilityItem({
    required this.category,
    this.color,
    this.style,
    this.subcategory,
    this.name,
  });

  final String category;
  final String? color;
  final String? style;
  final String? subcategory;
  final String? name;
}

class NormalizedItem {
  const NormalizedItem(this.category, this.color, this.style, this.subtype);

  final String category;
  final String color;
  final String style;
  final String subtype;

  Map<String, String> toJson() => {
    'category': category,
    'color': color,
    'style': style,
    'subtype': subtype,
  };
}

class CompatibilityResult {
  const CompatibilityResult(this.score, this.logit, this.features, this.items);

  /// In (0, 1); higher means more compatible. Compare between candidates.
  final double score;
  final double logit;

  /// Values in the model's feature_order.
  final List<double> features;
  final List<NormalizedItem> items;
}

/// Steps 1-3 of the contract: ASCII lowercase, every run of characters
/// outside [a-z0-9] becomes one space, padded with a space on both sides.
String normalizeText(String? text) {
  if (text == null || text.isEmpty) return ' ';
  final out = StringBuffer();
  var previousSpace = true;
  for (final unit in text.codeUnits) {
    var code = unit;
    if (code >= 65 && code <= 90) code += 32;
    final isAlnum = (code >= 97 && code <= 122) || (code >= 48 && code <= 57);
    if (isAlnum) {
      out.writeCharCode(code);
      previousSpace = false;
    } else if (!previousSpace) {
      out.write(' ');
      previousSpace = true;
    }
  }
  final body = out.toString().trim();
  return body.isEmpty ? ' ' : ' $body ';
}

class KeywordTable {
  KeywordTable._(
    this._phrases,
    this._values,
    this._matchLast,
    this._lowPriority,
  );

  factory KeywordTable.fromJson(Map<String, dynamic> json) {
    final match = json['match'] as String;
    if (match != 'first' && match != 'last') {
      throw FormatException('Unsupported match mode: $match');
    }
    final phrases = <String>[];
    final values = <String>[];
    for (final entry in json['phrases'] as List<dynamic>) {
      final pair = entry as List<dynamic>;
      phrases.add(pair[0] as String);
      values.add(pair[1] as String);
    }
    return KeywordTable._(phrases, values, match == 'last', {
      for (final v in json['low_priority_values'] as List<dynamic>) v as String,
    });
  }

  final List<String> _phrases;
  final List<String> _values;
  final bool _matchLast;
  final Set<String> _lowPriority;

  String lookup(String? text) {
    final padded = normalizeText(text);
    if (padded == ' ') return unknownValue;
    int? bestIndex;
    int? bestLowIndex;
    for (var order = 0; order < _phrases.length; order++) {
      final phrase = _phrases[order];
      final start = padded.indexOf(' $phrase ');
      if (start < 0) continue;
      final isLow = _lowPriority.contains(_values[order]);
      final current = isLow ? bestLowIndex : bestIndex;
      if (current == null || _better(padded, order, current)) {
        if (isLow) {
          bestLowIndex = order;
        } else {
          bestIndex = order;
        }
      }
    }
    if (bestIndex != null) return _values[bestIndex];
    if (bestLowIndex != null) return _values[bestLowIndex];
    return unknownValue;
  }

  bool _better(String padded, int candidate, int current) {
    final a = _phrases[candidate];
    final b = _phrases[current];
    final startA = padded.indexOf(' $a ');
    final startB = padded.indexOf(' $b ');
    if (_matchLast) {
      final endA = startA + a.length;
      final endB = startB + b.length;
      if (endA != endB) return endA > endB;
    } else if (startA != startB) {
      return startA < startB;
    }
    if (a.length != b.length) return a.length > b.length;
    return candidate < current;
  }
}

class _PairTable {
  _PairTable(this.index, this.matrix);
  final Map<String, int> index;
  final List<List<double>> matrix;
}

class CompatibilityModel {
  CompatibilityModel._(
    this._tables, {
    required this.modelVersion,
    required this.scoredCategories,
    required this.featureOrder,
    required this.intercept,
    required this.coefficients,
    required this.means,
    required this.scales,
    required this.color,
    required this.style,
    required this.subtype,
    required this.neutral,
  });

  /// Validates and loads a decoded model_v1.json. Throws [FormatException]
  /// on any schema problem so the caller can fall back to OutfitEngine.
  factory CompatibilityModel.fromJson(Map<String, dynamic> json) {
    if (json['schema_version'] != supportedSchemaVersion) {
      throw FormatException('Unsupported schema ${json['schema_version']}');
    }
    if (json['model_type'] != 'logistic_regression') {
      throw FormatException('Unsupported model type ${json['model_type']}');
    }
    final vocab = json['normalization_vocabulary'] as Map<String, dynamic>;
    final params = json['model_parameters'] as Map<String, dynamic>;
    List<double> doubles(String key) => [
      for (final v in params[key] as List<dynamic>) (v as num).toDouble(),
    ];
    final featureOrder = [
      for (final v in json['feature_order'] as List<dynamic>) v as String,
    ];
    final coefficients = doubles('coefficients');
    final means = doubles('feature_means');
    final scales = doubles('feature_scales');
    for (final name in featureOrder) {
      if (!allFeatures.contains(name)) {
        throw FormatException('Unknown feature $name');
      }
    }
    if (coefficients.length != featureOrder.length ||
        means.length != featureOrder.length ||
        scales.length != featureOrder.length ||
        scales.any((s) => s == 0 || !s.isFinite)) {
      throw const FormatException(
        'Parameter vectors do not match feature_order',
      );
    }
    final tables = <String, _PairTable>{};
    final rawTables = json['compatibility_tables'] as Map<String, dynamic>;
    for (final name in const ['color', 'slot_color', 'style', 'subtype']) {
      final table = rawTables[name] as Map<String, dynamic>;
      final keys = [
        for (final k in table['keys'] as List<dynamic>) k as String,
      ];
      final matrix = [
        for (final row in table['matrix'] as List<dynamic>)
          [for (final v in row as List<dynamic>) (v as num).toDouble()],
      ];
      if (matrix.length != keys.length ||
          matrix.any((row) => row.length != keys.length)) {
        throw FormatException('Table $name is not square');
      }
      tables[name] = _PairTable({
        for (var i = 0; i < keys.length; i++) keys[i]: i,
      }, matrix);
    }
    return CompatibilityModel._(
      tables,
      modelVersion: json['model_version'] as String,
      scoredCategories: [
        for (final c in vocab['scored_categories'] as List<dynamic>)
          c as String,
      ],
      featureOrder: featureOrder,
      intercept: (params['intercept'] as num).toDouble(),
      coefficients: coefficients,
      means: means,
      scales: scales,
      color: KeywordTable.fromJson(vocab['color'] as Map<String, dynamic>),
      style: KeywordTable.fromJson(vocab['style'] as Map<String, dynamic>),
      subtype: KeywordTable.fromJson(vocab['subtype'] as Map<String, dynamic>),
      neutral: {
        for (final c in vocab['neutral_colors'] as List<dynamic>) c as String,
      },
    );
  }

  static const allFeatures = [
    'color_pmi_mean',
    'color_pmi_min',
    'slot_color_pmi_mean',
    'slot_color_pmi_min',
    'style_pmi_mean',
    'style_pmi_min',
    'subtype_pmi_mean',
    'subtype_pmi_min',
    'accent_color_count',
    'distinct_color_count',
    'distinct_style_count',
    'style_conflict_rate',
    'unknown_color_rate',
    'unknown_style_rate',
    'unknown_subtype_rate',
    'has_outerwear',
    'is_dress_outfit',
  ];

  final String modelVersion;
  final List<String> scoredCategories;
  final List<String> featureOrder;
  final double intercept;
  final List<double> coefficients;
  final List<double> means;
  final List<double> scales;
  final KeywordTable color;
  final KeywordTable style;
  final KeywordTable subtype;

  /// Colors that do not count as accents.
  final Set<String> neutral;
  final Map<String, _PairTable> _tables;

  /// Normalizes one item (cache this per wardrobe item; it only changes
  /// when the item is edited).
  NormalizedItem normalize(CompatibilityItem item) {
    var subtypeValue = subtype.lookup(item.subcategory);
    if (subtypeValue == unknownValue) subtypeValue = subtype.lookup(item.name);
    return NormalizedItem(
      item.category,
      color.lookup(item.color),
      style.lookup(item.style),
      subtypeValue,
    );
  }

  /// Keeps scored categories only, stably ordered by scored_categories.
  List<NormalizedItem> orderScored(List<NormalizedItem> items) {
    final indexed = <(int, int, NormalizedItem)>[];
    for (var i = 0; i < items.length; i++) {
      final rank = scoredCategories.indexOf(items[i].category);
      if (rank >= 0) indexed.add((rank, i, items[i]));
    }
    indexed.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    return [for (final entry in indexed) entry.$3];
  }

  /// Returns null when no item is in a scored category.
  CompatibilityResult? score(List<CompatibilityItem> items) =>
      scoreNormalized([for (final item in items) normalize(item)]);

  CompatibilityResult? scoreNormalized(List<NormalizedItem> items) {
    final ordered = orderScored(items);
    if (ordered.isEmpty) return null;
    final all = computeAllFeatures(ordered);
    final vector = [for (final name in featureOrder) all[name]!];
    var z = intercept;
    for (var i = 0; i < vector.length; i++) {
      z += coefficients[i] * ((vector[i] - means[i]) / scales[i]);
    }
    return CompatibilityResult(_sigmoid(z), z, vector, ordered);
  }

  static double _sigmoid(double z) {
    if (z >= 0) return 1.0 / (1.0 + math.exp(-z));
    final e = math.exp(z);
    return e / (1.0 + e);
  }

  (double, double) _tableStats(String name, List<String?> keys) {
    final table = _tables[name]!;
    var total = 0.0;
    var count = 0;
    var minimum = double.infinity;
    for (var i = 0; i < keys.length; i++) {
      for (var j = i + 1; j < keys.length; j++) {
        final a = keys[i];
        final b = keys[j];
        if (a == null || b == null) continue;
        final ia = table.index[a];
        final ib = table.index[b];
        if (ia == null || ib == null) continue;
        final value = table.matrix[ia][ib];
        total += value;
        count += 1;
        if (value < minimum) minimum = value;
      }
    }
    if (count == 0) return (0.0, 0.0);
    return (total / count, minimum);
  }

  Map<String, double> computeAllFeatures(List<NormalizedItem> items) {
    final n = items.length;
    String? known(String value) => value == unknownValue ? null : value;
    final features = <String, double>{};
    var stats = _tableStats('color', [for (final x in items) known(x.color)]);
    features['color_pmi_mean'] = stats.$1;
    features['color_pmi_min'] = stats.$2;
    stats = _tableStats('slot_color', [
      for (final x in items)
        x.color == unknownValue ? null : '${x.category}|${x.color}',
    ]);
    features['slot_color_pmi_mean'] = stats.$1;
    features['slot_color_pmi_min'] = stats.$2;
    stats = _tableStats('style', [for (final x in items) known(x.style)]);
    features['style_pmi_mean'] = stats.$1;
    features['style_pmi_min'] = stats.$2;
    stats = _tableStats('subtype', [for (final x in items) known(x.subtype)]);
    features['subtype_pmi_mean'] = stats.$1;
    features['subtype_pmi_min'] = stats.$2;
    final knownColors = {
      for (final x in items)
        if (x.color != unknownValue) x.color,
    };
    final knownStyles = {
      for (final x in items)
        if (x.style != unknownValue) x.style,
    };
    features['accent_color_count'] = knownColors
        .where((c) => !neutral.contains(c))
        .length
        .toDouble();
    features['distinct_color_count'] = knownColors.length.toDouble();
    features['distinct_style_count'] = knownStyles.length.toDouble();
    var pairs = 0;
    var conflicts = 0;
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        pairs += 1;
        final a = items[i].style;
        final b = items[j].style;
        if (a != unknownValue && b != unknownValue && a != b) conflicts += 1;
      }
    }
    features['style_conflict_rate'] = pairs == 0 ? 0.0 : conflicts / pairs;
    features['unknown_color_rate'] =
        items.where((x) => x.color == unknownValue).length / n;
    features['unknown_style_rate'] =
        items.where((x) => x.style == unknownValue).length / n;
    features['unknown_subtype_rate'] =
        items.where((x) => x.subtype == unknownValue).length / n;
    features['has_outerwear'] = items.any((x) => x.category == 'outerwear')
        ? 1.0
        : 0.0;
    features['is_dress_outfit'] = items.any((x) => x.category == 'dresses')
        ? 1.0
        : 0.0;
    return features;
  }
}
