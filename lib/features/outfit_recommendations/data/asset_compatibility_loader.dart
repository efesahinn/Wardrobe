import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/learned_compatibility.dart';

/// Switch for demos: `flutter run --dart-define=LEARNED_COMPATIBILITY=false`
/// restores the original rule-only Smart Generate.
const learnedCompatibilityEnabled = bool.fromEnvironment(
  'LEARNED_COMPATIBILITY',
  defaultValue: true,
);

const compatibilityModelAsset = 'assets/ml/model_v1.json';

/// Loads the bundled model once. Never throws: any missing asset, invalid
/// JSON or unsupported schema yields null, and Smart Generate keeps its rules.
Future<LearnedCompatibility?> loadLearnedCompatibility({
  AssetBundle? bundle,
  String asset = compatibilityModelAsset,
}) async {
  try {
    final data = await (bundle ?? rootBundle).load(asset);
    final text = utf8.decode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    final model = LearnedCompatibility.fromJson(
      jsonDecode(text) as Map<String, dynamic>,
    );
    if (kDebugMode) {
      debugPrint(
        'compatibility_model loaded=true version=${model.modelVersion}',
      );
    }
    return model;
  } catch (_) {
    if (kDebugMode) debugPrint('compatibility_model loaded=false');
    return null;
  }
}
