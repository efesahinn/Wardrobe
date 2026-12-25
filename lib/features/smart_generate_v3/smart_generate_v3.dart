import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../outfit_recommendations/domain/outfit_engine.dart';
import '../wardrobe/domain/clothing_item.dart';
import 'data/embedding_cache.dart';
import 'data/onnx_visual_runtime.dart';
import 'data/v3_settings_store.dart';
import 'domain/image_preprocessor.dart';
import 'domain/visual_model_manifest.dart';
import 'domain/visual_reranker.dart';

/// Compile-time kill switch: `--dart-define=SMART_GENERATE_V3=false` hides
/// the experimental toggle entirely.
const smartGenerateV3Available = bool.fromEnvironment(
  'SMART_GENERATE_V3',
  defaultValue: true,
);

class SmartGenerateV3Outcome {
  const SmartGenerateV3Outcome({
    required this.outfits,
    required this.usedVisual,
    this.fallbackReason,
    this.elapsed = Duration.zero,
    this.embeddedNow = 0,
    this.scoredCandidates = 0,
  });

  final List<OutfitRecommendation> outfits;
  final bool usedVisual;

  /// Why v2 was kept; null when v3 ranked the outfits.
  final String? fallbackReason;
  final Duration elapsed;
  final int embeddedNow;
  final int scoredCandidates;
}

typedef RuntimeOpener =
    Future<VisualRuntime> Function(VisualModelManifest manifest);
typedef ManifestLoader = Future<VisualModelManifest> Function();
typedef ImageBytesReader = Future<Uint8List?> Function(ClothingItem item);
typedef _EmbeddingBatch = ({Map<String, Float32List> embeddings, int computed});

/// SHA-256 of each photo, off the UI isolate.
Future<List<String>> hashInIsolate(List<Uint8List> photos) =>
    Isolate.run(() => [for (final p in photos) sha256.convert(p).toString()]);

/// Preprocessed tensors (null for undecodable photos), off the UI isolate.
Future<List<Float32List?>> preprocessInIsolate(
  List<Uint8List> photos,
  List<double> mean,
  List<double> std,
) => Isolate.run(() {
  final pre = VisualImagePreprocessor(mean: mean, std: std);
  return <Float32List?>[
    for (final bytes in photos) _tryTensor(pre, bytes),
  ];
});

Float32List? _tryTensor(VisualImagePreprocessor pre, Uint8List bytes) {
  try {
    return pre.tensor(bytes);
  } catch (_) {
    return null;
  }
}

Future<VisualModelManifest> loadBundledManifest({AssetBundle? bundle}) async {
  final text = await (bundle ?? rootBundle).loadString(
    VisualModelManifest.asset,
  );
  return VisualModelManifest.fromJson(jsonDecode(text) as Map<String, dynamic>);
}

Future<Uint8List?> readLocalPhoto(ClothingItem item) async {
  final reference = item.imageReference;
  if (reference == null || reference.isEmpty) return null;
  final file = File(reference);
  if (!await file.exists()) return null;
  return file.readAsBytes();
}

/// Experimental, offline visual re-ranker for Smart Generate.
///
/// Contract (see docs/SMART_GENERATE_V3.md):
/// * v2 builds and filters candidates; v3 only re-orders v2's best
///   candidates and v2's own diversity step picks the final outfits.
/// * Any problem (switch off, model files missing or altered, session or
///   inference error, embeddings not ready within [timeBudget]) returns v2's
///   own result unchanged, with a reason.
/// * Garments without a usable photo get a neutral visual score.
class SmartGenerateV3 {
  SmartGenerateV3({
    SmartGenerateV3SettingsStore? settings,
    EmbeddingCache? cache,
    ManifestLoader? manifestLoader,
    RuntimeOpener? runtimeOpener,
    ImageBytesReader? imageReader,
    this.timeBudget = const Duration(seconds: 8),
    this.alpha = 0.5,
    this.embedBatch = 8,
  }) : _settings = settings ?? SmartGenerateV3SettingsStore(),
       _cache = cache ?? EmbeddingCache(),
       _manifestLoader = manifestLoader ?? loadBundledManifest,
       _runtimeOpener = runtimeOpener ?? OnnxVisualRuntime.open,
       _imageReader = imageReader ?? readLocalPhoto;

  final SmartGenerateV3SettingsStore _settings;
  final EmbeddingCache _cache;
  final ManifestLoader _manifestLoader;
  final RuntimeOpener _runtimeOpener;
  final ImageBytesReader _imageReader;
  final Duration timeBudget;
  final double alpha;
  final int embedBatch;

  Future<({VisualModelManifest manifest, VisualRuntime runtime})>? _ready;
  Future<void> _embedding = Future.value();
  bool? _enabled;

  Future<bool> isEnabled() async => _enabled ??= await _settings.loadEnabled();

  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    try {
      await _settings.saveEnabled(enabled);
    } catch (_) {
      // The switch still applies for this session.
    }
  }

  /// Opens the model once. A failure is remembered for this app session, so
  /// a broken install costs one attempt, not one per generation.
  Future<({VisualModelManifest manifest, VisualRuntime runtime})> _open() =>
      _ready ??= () async {
        final manifest = await _manifestLoader();
        if (manifest.preprocessId != VisualImagePreprocessor.id) {
          throw const FormatException('Unsupported preprocessing.');
        }
        final runtime = await _runtimeOpener(manifest);
        return (manifest: manifest, runtime: runtime);
      }();

  /// [v2Candidates]: v2's ranked candidates before its diversity step.
  /// [v2Result]: v2's final outfits, returned unchanged on any fallback.
  /// [diversify]: v2's own diversity step (`OutfitEngine.diversify`).
  Future<SmartGenerateV3Outcome> rerank({
    required List<OutfitRecommendation> v2Candidates,
    required List<OutfitRecommendation> v2Result,
    required List<ClothingItem> wardrobe,
    required List<OutfitRecommendation> Function(List<OutfitRecommendation>)
    diversify,
    Duration? timeBudget,
  }) async {
    final budget = timeBudget ?? this.timeBudget;
    final watch = Stopwatch()..start();
    SmartGenerateV3Outcome fallback(String reason, {int embedded = 0}) =>
        SmartGenerateV3Outcome(
          outfits: v2Result,
          usedVisual: false,
          fallbackReason: reason,
          elapsed: watch.elapsed,
          embeddedNow: embedded,
        );
    if (v2Candidates.isEmpty) return fallback('no candidates');
    final ({VisualModelManifest manifest, VisualRuntime runtime}) model;
    try {
      model = await _open();
    } on ModelIntegrityException catch (error) {
      return fallback('model files not installed or altered (${error.message})');
    } catch (error) {
      return fallback('model failed to initialize (${error.runtimeType})');
    }
    final reranker = VisualReranker(
      logitMean: model.manifest.logitMean,
      logitStd: model.manifest.logitStd,
      alpha: alpha,
    );
    final pool = reranker.pool(v2Candidates);
    final needed = <String, ClothingItem>{
      for (final outfit in pool)
        for (final item in outfit.items)
          if (visualSlot(item.category) != null) item.id: item,
    };
    unawaited(
      _cache
          .purgeExcept(wardrobe.map((i) => i.id).toSet())
          .catchError((Object _) => 0),
    );
    final job = _embedding.then(
      (_) => _embedAll(needed.values.toList(), model.manifest, model.runtime),
    );
    _embedding = job.then<void>((_) {}, onError: (Object _) {});
    final race = Completer<_EmbeddingBatch?>();
    final timer = Timer(budget, () {
      if (!race.isCompleted) race.complete(null);
    });
    job.then(
      (value) {
        if (!race.isCompleted) race.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!race.isCompleted) race.completeError(error, stack);
      },
    );
    final _EmbeddingBatch? ready;
    try {
      ready = await race.future;
    } catch (error) {
      return fallback('embedding failed (${error.runtimeType})');
    } finally {
      timer.cancel();
    }
    if (ready == null) {
      return fallback('garment embeddings still being prepared');
    }
    final embeddings = ready.embeddings;
    // Candidates with a photo-less garment keep a neutral visual score.
    final scorable = <int>[];
    for (var i = 0; i < pool.length; i++) {
      final ok = pool[i].items.every(
        (item) =>
            visualSlot(item.category) == null ||
            embeddings.containsKey(item.id),
      );
      if (ok) scorable.add(i);
    }
    if (scorable.isEmpty) {
      return fallback('no garment photos could be embedded', embedded: ready.computed);
    }
    try {
      final subset = [for (final i in scorable) pool[i]];
      final inputs = reranker.inputs(
        subset,
        embeddings,
        model.manifest.embeddingDim,
      );
      if (inputs == null) {
        return fallback('incomplete embeddings', embedded: ready.computed);
      }
      final logits = await model.runtime.score(
        items: inputs.items,
        slots: inputs.slots,
        mask: inputs.mask,
        batch: subset.length,
        width: inputs.width,
        embeddingDim: model.manifest.embeddingDim,
      );
      if (logits.length != subset.length || logits.any((v) => !v.isFinite)) {
        return fallback('invalid model output', embedded: ready.computed);
      }
      final all = Float32List(pool.length)
        ..fillRange(0, pool.length, model.manifest.logitMean);
      for (var k = 0; k < scorable.length; k++) {
        all[scorable[k]] = logits[k];
      }
      final ranked = reranker.combine(pool, all).ranked;
      final outfits = List<OutfitRecommendation>.unmodifiable(diversify(ranked));
      if (outfits.isEmpty) return fallback('empty result', embedded: ready.computed);
      if (kDebugMode) {
        debugPrint(
          'smart_generate_v3 scored=${subset.length} embedded_now=${ready.computed} ms=${watch.elapsedMilliseconds} model=${model.manifest.modelId}',
        );
      }
      return SmartGenerateV3Outcome(
        outfits: outfits,
        usedVisual: true,
        elapsed: watch.elapsed,
        embeddedNow: ready.computed,
        scoredCandidates: subset.length,
      );
    } catch (error) {
      return fallback('inference failed (${error.runtimeType})', embedded: ready.computed);
    }
  }

  Future<_EmbeddingBatch> _embedAll(
    List<ClothingItem> items,
    VisualModelManifest manifest,
    VisualRuntime runtime,
  ) async {
    final embeddings = <String, Float32List>{};
    final dim = manifest.embeddingDim;
    var computed = 0;
    // Chunks keep at most [embedBatch] photos in memory at a time.
    for (var start = 0; start < items.length; start += embedBatch) {
      final chunk = items.skip(start).take(embedBatch).toList();
      final photos = <ClothingItem, Uint8List>{};
      for (final item in chunk) {
        try {
          final bytes = await _imageReader(item);
          if (bytes != null && bytes.isNotEmpty) photos[item] = bytes;
        } catch (_) {
          // No usable photo: neutral visual score for this garment.
        }
      }
      if (photos.isEmpty) continue;
      final hashes = await hashInIsolate(photos.values.toList());
      final missing = <({ClothingItem item, Uint8List bytes, String sha})>[];
      var index = 0;
      for (final entry in photos.entries) {
        final sha = hashes[index++];
        final cached = await _cache.get(entry.key.id, manifest.embeddingKey, sha);
        if (cached != null && cached.length == dim) {
          embeddings[entry.key.id] = cached;
        } else {
          missing.add((item: entry.key, bytes: entry.value, sha: sha));
        }
      }
      if (missing.isEmpty) continue;
      final tensors = await preprocessInIsolate(
        [for (final m in missing) m.bytes],
        manifest.mean,
        manifest.std,
      );
      final ok = <int>[
        for (var i = 0; i < tensors.length; i++)
          if (tensors[i] != null) i,
      ];
      if (ok.isEmpty) continue;
      const plane = 3 * 224 * 224;
      final input = Float32List(ok.length * plane);
      for (var j = 0; j < ok.length; j++) {
        input.setRange(j * plane, (j + 1) * plane, tensors[ok[j]]!);
      }
      final output = await runtime.embed(input, ok.length);
      if (output.length != ok.length * dim) {
        throw StateError('Unexpected embedding size.');
      }
      for (var j = 0; j < ok.length; j++) {
        final entry = missing[ok[j]];
        final vector = Float32List.fromList(
          output.sublist(j * dim, (j + 1) * dim),
        );
        embeddings[entry.item.id] = vector;
        await _cache.put(entry.item.id, manifest.embeddingKey, entry.sha, vector);
        computed++;
      }
    }
    return (embeddings: embeddings, computed: computed);
  }

  /// Completes when no background embedding job is running. The UI uses this
  /// to keep its first-generation progress state visible during preparation.
  Future<void> whenIdle() => _embedding;

  Future<void> dispose() async {
    // Let a background embedding job finish before closing the cache. The
    // chained future never completes with an error.
    await _embedding;
    final ready = _ready;
    _ready = null;
    if (ready != null) {
      try {
        await (await ready).runtime.close();
      } catch (_) {
        // A model that never opened has nothing to close.
      }
    }
    await _cache.close();
  }
}
