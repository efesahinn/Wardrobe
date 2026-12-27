/// Parsed `assets/ml/v3/visual_model_manifest.json`, written by
/// `ml/visual` (`python -m visualml.export_v3`). Any missing or unexpected
/// field makes the manifest unusable, and Smart Generate stays on v2.
class VisualModelManifest {
  const VisualModelManifest({
    required this.modelId,
    required this.modelVersion,
    required this.encoderFile,
    required this.encoderSha256,
    required this.encoderBytes,
    required this.headFile,
    required this.headSha256,
    required this.headBytes,
    required this.preprocessId,
    required this.mean,
    required this.std,
    required this.slotVocab,
    required this.embeddingDim,
    required this.logitMean,
    required this.logitStd,
  });

  static const schema = 'wardrobe-visual-model-manifest/1';
  static const assetDirectory = 'assets/ml/v3/';
  static const asset = '${assetDirectory}visual_model_manifest.json';

  final String modelId;
  final String modelVersion;
  final String encoderFile;
  final String encoderSha256;
  final int encoderBytes;
  final String headFile;
  final String headSha256;
  final int headBytes;
  final String preprocessId;
  final List<double> mean;
  final List<double> std;
  final List<String> slotVocab;
  final int embeddingDim;
  final double logitMean;
  final double logitStd;

  String get encoderAsset => '$assetDirectory$encoderFile';
  String get headAsset => '$assetDirectory$headFile';

  /// Cache key for embeddings: a new head keeps them, a new encoder or new
  /// preprocessing invalidates them.
  String get embeddingKey => '$encoderSha256:$preprocessId';

  factory VisualModelManifest.fromJson(Map<String, dynamic> json) {
    if (json['schema'] != schema) {
      throw const FormatException('Unsupported visual model manifest.');
    }
    final encoder = json['encoder'] as Map<String, dynamic>;
    final head = json['head'] as Map<String, dynamic>;
    final preprocessing = json['preprocessing'] as Map<String, dynamic>;
    final calibration = json['calibration'] as Map<String, dynamic>;
    final output = encoder['output'] as Map<String, dynamic>;
    final shape = output['shape'] as List;
    List<double> doubles(Object? value) =>
        (value as List).map((v) => (v as num).toDouble()).toList();
    final manifest = VisualModelManifest(
      modelId: json['model_id'] as String,
      modelVersion: json['model_version'] as String,
      encoderFile: encoder['file'] as String,
      encoderSha256: encoder['sha256'] as String,
      encoderBytes: encoder['bytes'] as int,
      headFile: head['file'] as String,
      headSha256: head['sha256'] as String,
      headBytes: head['bytes'] as int,
      preprocessId: preprocessing['id'] as String,
      mean: doubles(preprocessing['mean']),
      std: doubles(preprocessing['std']),
      slotVocab: (head['slot_vocab'] as List).cast<String>(),
      embeddingDim: shape.last as int,
      logitMean: (calibration['logit_mean'] as num).toDouble(),
      logitStd: (calibration['logit_std'] as num).toDouble(),
    );
    if (manifest.mean.length != 3 ||
        manifest.std.length != 3 ||
        manifest.logitStd <= 0 ||
        manifest.embeddingDim <= 0 ||
        manifest.slotVocab.isEmpty ||
        manifest.encoderSha256.length != 64 ||
        manifest.headSha256.length != 64) {
      throw const FormatException('Invalid visual model manifest.');
    }
    return manifest;
  }
}
