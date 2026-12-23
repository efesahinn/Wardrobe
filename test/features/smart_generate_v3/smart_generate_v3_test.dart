import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/outfit_engine.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/embedding_cache.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/onnx_visual_runtime.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/v3_settings_store.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/domain/visual_model_manifest.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/domain/visual_reranker.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/smart_generate_v3.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

import 'v3_test_support.dart';

class _Harness {
  _Harness({
    required this.service,
    required this.wardrobe,
    required this.candidates,
    required this.v2,
    required this.engine,
  });

  final SmartGenerateV3 service;
  final List<ClothingItem> wardrobe;
  final List<OutfitRecommendation> candidates;
  final List<OutfitRecommendation> v2;
  final OutfitEngine engine;

  Future<SmartGenerateV3Outcome> run({Duration? timeBudget}) => service.rerank(
    v2Candidates: candidates,
    v2Result: v2,
    wardrobe: wardrobe,
    diversify: engine.diversify,
    timeBudget: timeBudget,
  );
}

Future<_Harness> _harness({
  FakeVisualRuntime? runtime,
  Future<VisualRuntime> Function(VisualModelManifest)? opener,
  Future<Uint8List?> Function(ClothingItem)? reader,
  Duration timeBudget = const Duration(seconds: 20),
  List<ClothingItem>? wardrobe,
}) async {
  final directory = await Directory.systemTemp.createTemp('sgv3-service-');
  final cache = EmbeddingCache(
    databaseFactory: databaseFactoryFfi,
    path: '${directory.path}${Platform.pathSeparator}${EmbeddingCache.fileName}',
  );
  final service = SmartGenerateV3(
    settings: SmartGenerateV3SettingsStore(
      directoryProvider: () async => directory,
    ),
    cache: cache,
    manifestLoader: () async => committedManifest(),
    runtimeOpener: opener ?? (_) async => runtime ?? FakeVisualRuntime(),
    imageReader: reader ?? (item) async => photoFor(item.id),
    timeBudget: timeBudget,
  );
  addTearDown(() async {
    await service.dispose();
    await directory.delete(recursive: true);
  });
  final items = wardrobe ?? sampleWardrobe();
  const engine = OutfitEngine();
  List<OutfitRecommendation>? candidates;
  final v2 = engine.recommend(
    wardrobe: items,
    occasion: OutfitOccasion.casual,
    season: ClothingSeason.winter,
    onRankedCandidates: (ranked) => candidates = ranked,
  );
  return _Harness(
    service: service,
    wardrobe: items,
    candidates: candidates ?? const [],
    v2: v2,
    engine: engine,
  );
}

Set<String> _keys(Iterable<OutfitRecommendation> outfits) =>
    outfits.map(VisualReranker.outfitKey).toSet();

void main() {
  setUpAll(sqfliteFfiInit);

  test('the experimental switch is off by default and persists', () async {
    final h = await _harness();
    expect(await h.service.isEnabled(), isFalse);
    await h.service.setEnabled(true);
    expect(await h.service.isEnabled(), isTrue);
  });

  test('ranks v2 candidates only and keeps every v2 constraint', () async {
    final runtime = FakeVisualRuntime();
    final h = await _harness(runtime: runtime);
    final outcome = await h.run();
    expect(outcome.usedVisual, isTrue, reason: outcome.fallbackReason);
    expect(outcome.outfits, isNotEmpty);
    expect(outcome.outfits.length, lessThanOrEqualTo(3));
    // Every v3 outfit is an outfit v2 built (valid structure, weather,
    // season and occasion rules), with the same garments.
    expect(_keys(h.candidates), containsAll(_keys(outcome.outfits)));
    for (final outfit in outcome.outfits) {
      expect(isCompleteOutfit(outfit.items), isTrue);
    }
    expect(runtime.scoreCalls, 1);
    expect(outcome.scoredCandidates, lessThanOrEqualTo(160));
  });

  test('embeddings are cached: a second run embeds nothing', () async {
    final runtime = FakeVisualRuntime();
    final h = await _harness(runtime: runtime);
    final first = await h.run();
    expect(first.embeddedNow, greaterThan(0));
    final embedded = runtime.embeddedImages;
    final second = await h.run();
    expect(second.usedVisual, isTrue);
    expect(second.embeddedNow, 0);
    expect(runtime.embeddedImages, embedded);
    expect(_keys(second.outfits), _keys(first.outfits));
  });

  group('falls back to the unchanged v2 result', () {
    Future<void> expectV2(_Harness h, String reason) async {
      final outcome = await h.run(timeBudget: const Duration(seconds: 30));
      expect(outcome.usedVisual, isFalse);
      expect(outcome.fallbackReason, contains(reason));
      expect(identical(outcome.outfits, h.v2), isTrue);
    }

    test('when the model files are missing or altered', () async {
      final h = await _harness(
        opener: (_) async =>
            throw const ModelIntegrityException('missing asset x'),
      );
      await expectV2(h, 'not installed or altered');
    });

    test('when the model fails to initialize, and only tries once', () async {
      var attempts = 0;
      final h = await _harness(
        opener: (_) async {
          attempts++;
          throw StateError('no session');
        },
      );
      await expectV2(h, 'failed to initialize');
      await expectV2(h, 'failed to initialize');
      expect(attempts, 1);
    });

    test('when embedding fails', () async {
      final h = await _harness(runtime: FakeVisualRuntime(failEmbed: true));
      await expectV2(h, 'embedding failed');
    });

    test('when inference fails', () async {
      final h = await _harness(runtime: FakeVisualRuntime(failScore: true));
      await expectV2(h, 'inference failed');
    });

    test('when embeddings are not ready in time', () async {
      // The encoder is held until the test releases it, so the time budget
      // always expires first: the fallback does not depend on machine speed.
      final gate = Completer<void>();
      final runtime = FakeVisualRuntime()..gate = gate;
      final h = await _harness(runtime: runtime);
      final outcome = await h.run(timeBudget: const Duration(milliseconds: 50));
      expect(outcome.usedVisual, isFalse);
      expect(outcome.fallbackReason, contains('still being prepared'));
      expect(identical(outcome.outfits, h.v2), isTrue);

      // The job continues in the background; once it is done, the next run
      // uses the cached embeddings and embeds nothing new.
      gate.complete();
      await h.service.whenIdle();
      final embedded = runtime.embeddedImages;
      expect(embedded, greaterThan(0));
      final later = await h.run(timeBudget: const Duration(seconds: 30));
      expect(later.usedVisual, isTrue, reason: later.fallbackReason);
      expect(later.embeddedNow, 0);
      expect(runtime.embeddedImages, embedded);
    });

    test('when no garment has a usable photo', () async {
      final h = await _harness(reader: (_) async => null);
      await expectV2(h, 'no garment photos');
    });

    test('when there are no candidates', () async {
      final h = await _harness(
        wardrobe: [garment('only-top', ClothingCategory.tops)],
      );
      await expectV2(h, 'no candidates');
    });
  });

  test('garments without a photo get a neutral score, not an error', () async {
    final h = await _harness(
      reader: (item) async =>
          item.category == ClothingCategory.dresses ? null : photoFor(item.id),
    );
    final outcome = await h.run();
    expect(outcome.usedVisual, isTrue);
    expect(_keys(h.candidates), containsAll(_keys(outcome.outfits)));
  });

  test('undecodable photos are skipped like missing photos', () async {
    final h = await _harness(
      reader: (item) async => item.category == ClothingCategory.shoes
          ? Uint8List.fromList([1, 2, 3])
          : photoFor(item.id),
    );
    final outcome = await h.run();
    // Every candidate has shoes, so nothing is scorable: v2 is kept.
    expect(outcome.usedVisual, isFalse);
    expect(identical(outcome.outfits, h.v2), isTrue);
  });
}
