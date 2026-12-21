import '../../wardrobe/domain/clothing_item.dart';
import 'compatibility_scorer.dart';

/// The offline compatibility model (assets/ml/model_v1.json) plus the weight
/// that turns its log-odds into OutfitEngine points.
///
/// Pure Dart: no Flutter, network or plugin dependency. See
/// ml/reports/integration_contract.md for the model and its validation.
class LearnedCompatibility {
  LearnedCompatibility(this.model, {this.weight = defaultWeight});

  /// Builds the model from a decoded model_v1.json. Throws [FormatException]
  /// on any schema problem, so callers can fall back to the rule engine.
  factory LearnedCompatibility.fromJson(Map<String, dynamic> json) {
    final model = CompatibilityModel.fromJson(json);
    final metadata = json['model_metadata'];
    final lambda = metadata is Map<String, dynamic>
        ? metadata['recommended_hybrid_lambda']
        : null;
    final weight = lambda is num && lambda.isFinite && lambda > 0
        ? lambda.toDouble()
        : defaultWeight;
    return LearnedCompatibility(model, weight: weight);
  }

  /// Validated on the held-out split; one logit unit is about 16 points,
  /// which outweighs a single occasion match (+8).
  static const double defaultWeight = 16;

  final CompatibilityModel model;
  final double weight;

  String get modelVersion => model.modelVersion;

  /// Normalizes the fields the model reads. Depends only on the item, so
  /// callers cache it per item for one ranking pass.
  NormalizedItem normalize(ClothingItem item) => model.normalize(
    CompatibilityItem(
      category: item.category.name,
      color: item.color,
      style: item.style,
      subcategory: item.subcategory,
      name: item.name,
    ),
  );

  /// Integer points that replace the rule-based colour-pair sum, or null when
  /// the model cannot score [pieces]; the caller then keeps the rule.
  int? points(List<NormalizedItem> pieces) {
    final result = model.scoreNormalized(pieces);
    if (result == null || !result.logit.isFinite) return null;
    return (weight * result.logit).round();
  }
}
