import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../domain/visual_model_manifest.dart';
import '../domain/visual_reranker.dart';

Future<String> _sha256InIsolate(Uint8List bytes) =>
    Isolate.run(() => sha256.convert(bytes).toString());

class ModelIntegrityException implements Exception {
  const ModelIntegrityException(this.message);
  final String message;
  @override
  String toString() => 'ModelIntegrityException: $message';
}

/// Smart Generate v3 on ONNX Runtime (flutter_onnxruntime). Opening checks
/// the bundled files against the manifest's byte sizes and SHA-256 hashes
/// before any session is created; a mismatch throws and v2 stays in use.
class OnnxVisualRuntime implements VisualRuntime {
  OnnxVisualRuntime._(this._encoder, this._head);

  final OrtSession _encoder;
  final OrtSession _head;

  static Future<OnnxVisualRuntime> open(
    VisualModelManifest manifest, {
    AssetBundle? bundle,
    int threads = 2,
  }) async {
    final assets = bundle ?? rootBundle;
    await _verify(assets, manifest.encoderAsset, manifest.encoderBytes,
        manifest.encoderSha256);
    await _verify(
        assets, manifest.headAsset, manifest.headBytes, manifest.headSha256);
    final ort = OnnxRuntime();
    final options = OrtSessionOptions(intraOpNumThreads: threads);
    final encoder = await ort.createSessionFromAsset(
      manifest.encoderAsset,
      options: options,
    );
    try {
      final head = await ort.createSessionFromAsset(
        manifest.headAsset,
        options: options,
      );
      return OnnxVisualRuntime._(encoder, head);
    } catch (_) {
      await encoder.close();
      rethrow;
    }
  }

  static Future<void> _verify(
    AssetBundle bundle,
    String asset,
    int bytes,
    String sha256Hex,
  ) async {
    final ByteData data;
    try {
      data = await bundle.load(asset);
    } catch (_) {
      throw ModelIntegrityException('missing asset $asset');
    }
    if (data.lengthInBytes != bytes) {
      throw ModelIntegrityException('size mismatch for $asset');
    }
    final view = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final digest = await _sha256InIsolate(view);
    if (digest != sha256Hex) {
      throw ModelIntegrityException('SHA-256 mismatch for $asset');
    }
  }

  @override
  Future<Float32List> embed(Float32List images, int count) async {
    final input = await OrtValue.fromList(images, [count, 3, 224, 224]);
    Map<String, OrtValue>? outputs;
    try {
      outputs = await _encoder.run({'image': input});
      final values = await outputs['embedding']!.asFlattenedList();
      return Float32List.fromList([for (final v in values) (v as num).toDouble()]);
    } finally {
      await input.dispose();
      for (final value in outputs?.values ?? const <OrtValue>[]) {
        await value.dispose();
      }
    }
  }

  @override
  Future<Float32List> score({
    required Float32List items,
    required Int64List slots,
    required List<bool> mask,
    required int batch,
    required int width,
    required int embeddingDim,
  }) async {
    final itemsValue = await OrtValue.fromList(items, [batch, width, embeddingDim]);
    final slotsValue = await OrtValue.fromList(slots, [batch, width]);
    final maskValue = await OrtValue.fromList(mask, [batch, width]);
    Map<String, OrtValue>? outputs;
    try {
      outputs = await _head.run({
        'items': itemsValue,
        'slots': slotsValue,
        'mask': maskValue,
      });
      final values = await outputs['logit']!.asFlattenedList();
      return Float32List.fromList([for (final v in values) (v as num).toDouble()]);
    } finally {
      await itemsValue.dispose();
      await slotsValue.dispose();
      await maskValue.dispose();
      for (final value in outputs?.values ?? const <OrtValue>[]) {
        await value.dispose();
      }
    }
  }

  @override
  Future<void> close() async {
    await _encoder.close();
    await _head.close();
  }
}
