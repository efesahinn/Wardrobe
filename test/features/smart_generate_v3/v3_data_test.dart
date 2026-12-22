import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/embedding_cache.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/onnx_visual_runtime.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/v3_settings_store.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/domain/image_preprocessor.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/domain/visual_model_manifest.dart';

import 'v3_test_support.dart';

class _MapBundle extends CachingAssetBundle {
  _MapBundle(this.assets);
  final Map<String, Uint8List> assets;

  @override
  Future<ByteData> load(String key) async {
    final data = assets[key];
    if (data == null) throw StateError('Unable to load asset: $key');
    return ByteData.sublistView(data);
  }
}

Map<String, dynamic> _manifestJson() =>
    jsonDecode(File(VisualModelManifest.asset).readAsStringSync())
        as Map<String, dynamic>;

Future<Directory> _temp(String prefix) async {
  final directory = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

void main() {
  setUpAll(sqfliteFfiInit);

  group('manifest', () {
    test('committed manifest is the validated v3 model', () {
      final manifest = committedManifest();
      expect(manifest.preprocessId, VisualImagePreprocessor.id);
      expect(
        manifest.encoderSha256,
        '8c9b788d5872102e68fd41af56b99e3472ab6d4a178abba38543db70e3c741fd',
      );
      expect(manifest.encoderBytes, 45069026);
      expect(
        manifest.headSha256,
        '6d868c87c595084c3d16620f1a1649cd31655c380de4bbe51a57390068885114',
      );
      expect(manifest.headBytes, 1338316);
      expect(manifest.embeddingDim, 512);
      expect(manifest.slotVocab, [
        'tops',
        'bottoms',
        'dresses',
        'outerwear',
        'shoes',
      ]);
      expect(manifest.logitStd, greaterThan(0));
      expect(manifest.encoderAsset, startsWith('assets/ml/v3/'));
      expect(manifest.embeddingKey, contains(manifest.encoderSha256));
    });

    test('rejects an unknown schema or invalid calibration', () {
      final wrongSchema = _manifestJson()..['schema'] = 'other/1';
      expect(
        () => VisualModelManifest.fromJson(wrongSchema),
        throwsFormatException,
      );
      final badStd = _manifestJson();
      (badStd['calibration'] as Map)['logit_std'] = 0;
      expect(() => VisualModelManifest.fromJson(badStd), throwsFormatException);
    });
  });

  group('model file verification', () {
    VisualModelManifest smallManifest(Uint8List encoder, Uint8List head) {
      final json = _manifestJson();
      (json['encoder'] as Map)
        ..['bytes'] = encoder.length
        ..['sha256'] = sha256.convert(encoder).toString();
      (json['head'] as Map)
        ..['bytes'] = head.length
        ..['sha256'] = sha256.convert(head).toString();
      return VisualModelManifest.fromJson(json);
    }

    final encoder = Uint8List.fromList(List.generate(64, (i) => i));
    final head = Uint8List.fromList(List.generate(32, (i) => 255 - i));

    test('missing files fail before any model session is created', () async {
      final manifest = smallManifest(encoder, head);
      await expectLater(
        OnnxVisualRuntime.open(manifest, bundle: _MapBundle({})),
        throwsA(isA<ModelIntegrityException>()),
      );
    });

    test('a file with the wrong size is rejected', () async {
      final manifest = smallManifest(encoder, head);
      await expectLater(
        OnnxVisualRuntime.open(
          manifest,
          bundle: _MapBundle({
            manifest.encoderAsset: Uint8List(10),
            manifest.headAsset: head,
          }),
        ),
        throwsA(isA<ModelIntegrityException>()),
      );
    });

    test('a file with the right size but other bytes is rejected', () async {
      final manifest = smallManifest(encoder, head);
      final altered = Uint8List.fromList(encoder)..[3] ^= 1;
      await expectLater(
        OnnxVisualRuntime.open(
          manifest,
          bundle: _MapBundle({
            manifest.encoderAsset: altered,
            manifest.headAsset: head,
          }),
        ),
        throwsA(
          isA<ModelIntegrityException>().having(
            (e) => e.message,
            'message',
            contains('SHA-256'),
          ),
        ),
      );
    });
  });

  group('embedding cache', () {
    test('creating a cache touches no database', () {
      // No platform database factory exists in unit tests; the default
      // factory must only be resolved when the cache is first used.
      expect(EmbeddingCache.new, returnsNormally);
      expect(() => EmbeddingCache().close(), returnsNormally);
    });

    test('stores vectors per garment, photo and model', () async {
      final directory = await _temp('sgv3-cache-');
      final cache = EmbeddingCache(
        databaseFactory: databaseFactoryFfi,
        path: '${directory.path}${Platform.pathSeparator}${EmbeddingCache.fileName}',
      );
      addTearDown(cache.close);
      final vector = Float32List.fromList(List.generate(512, (i) => i / 512));
      await cache.put('item-1', 'model-a', 'sha-1', vector);
      expect(await cache.get('item-1', 'model-a', 'sha-1'), orderedEquals(vector));
      // Edited photo, other model or other garment: no stale vector.
      expect(await cache.get('item-1', 'model-a', 'sha-2'), isNull);
      expect(await cache.get('item-1', 'model-b', 'sha-1'), isNull);
      expect(await cache.get('item-2', 'model-a', 'sha-1'), isNull);
      // Replacing the photo replaces the row.
      final updated = Float32List.fromList(List.filled(512, 0.5));
      await cache.put('item-1', 'model-a', 'sha-2', updated);
      expect(await cache.get('item-1', 'model-a', 'sha-2'), orderedEquals(updated));
      expect(await cache.count(), 1);
    });

    test('survives reopening and purges only deleted garments', () async {
      final directory = await _temp('sgv3-cache-');
      final path =
          '${directory.path}${Platform.pathSeparator}${EmbeddingCache.fileName}';
      final first = EmbeddingCache(databaseFactory: databaseFactoryFfi, path: path);
      final v = Float32List.fromList(List.filled(512, 0.25));
      await first.put('keep', 'm', 's', v);
      await first.put('gone', 'm', 's', v);
      await first.close();

      final second = EmbeddingCache(databaseFactory: databaseFactoryFfi, path: path);
      addTearDown(second.close);
      expect(await second.purgeExcept({'keep'}), 1);
      expect(await second.get('keep', 'm', 's'), orderedEquals(v));
      expect(await second.get('gone', 'm', 's'), isNull);
    });

    test('uses its own database file and leaves the wardrobe file alone', () async {
      final directory = await _temp('sgv3-cache-');
      final wardrobePath = '${directory.path}${Platform.pathSeparator}wardrobe.db';
      final wardrobe = await databaseFactoryFfi.openDatabase(
        wardrobePath,
        options: OpenDatabaseOptions(
          version: 3,
          onCreate: (db, _) =>
              db.execute('CREATE TABLE clothing_items (id INTEGER PRIMARY KEY)'),
        ),
      );
      await wardrobe.insert('clothing_items', {'id': 1});
      await wardrobe.close();
      final before = File(wardrobePath).readAsBytesSync();

      final cache = EmbeddingCache(
        databaseFactory: databaseFactoryFfi,
        path: '${directory.path}${Platform.pathSeparator}${EmbeddingCache.fileName}',
      );
      await cache.put('1', 'm', 's', Float32List(512));
      await cache.purgeExcept({});
      await cache.close();

      expect(File(wardrobePath).readAsBytesSync(), before);
    });
  });

  group('settings', () {
    test('v3 is off by default and when the file is invalid', () async {
      final directory = await _temp('sgv3-settings-');
      final store = SmartGenerateV3SettingsStore(
        directoryProvider: () async => directory,
      );
      expect(await store.loadEnabled(), isFalse);
      File(
        '${directory.path}${Platform.pathSeparator}smart_generate_v3_settings.json',
      ).writeAsStringSync('not json');
      expect(await store.loadEnabled(), isFalse);
    });

    test('the switch is remembered in its own file', () async {
      final directory = await _temp('sgv3-settings-');
      final store = SmartGenerateV3SettingsStore(
        directoryProvider: () async => directory,
      );
      await store.saveEnabled(true);
      expect(await store.loadEnabled(), isTrue);
      await store.saveEnabled(false);
      expect(await store.loadEnabled(), isFalse);
      expect(
        directory.listSync().map((e) => e.uri.pathSegments.last),
        ['smart_generate_v3_settings.json'],
      );
    });
  });
}
