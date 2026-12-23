import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/install_v3_models.dart';

class _Sink implements IOSink {
  final lines = <String>[];
  @override
  void writeln([Object? object = '']) => lines.add('$object');
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final _encoder = Uint8List.fromList(List.generate(300, (i) => i % 251));
final _head = Uint8List.fromList(List.generate(120, (i) => (i * 7) % 256));

String _path(Directory d, String name) =>
    '${d.path}${Platform.pathSeparator}$name';

Future<({Directory assets, Directory source, String manifest})> _setup({
  String encoderName = 'encoder.int8.onnx',
}) async {
  final root = await Directory.systemTemp.createTemp('sgv3-install-');
  addTearDown(() => root.delete(recursive: true));
  final assets = await Directory(_path(root, 'assets')).create();
  final source = await Directory(_path(root, 'source')).create();
  final manifest = _path(assets, 'visual_model_manifest.json');
  File(manifest).writeAsStringSync(
    jsonEncode({
      'schema': 'wardrobe-visual-model-manifest/1',
      'encoder': {
        'file': encoderName,
        'bytes': _encoder.length,
        'sha256': sha256.convert(_encoder).toString(),
      },
      'head': {
        'file': 'head.onnx',
        'bytes': _head.length,
        'sha256': sha256.convert(_head).toString(),
      },
    }),
  );
  // An unrelated file that must never be touched.
  File(_path(assets, 'keep.txt')).writeAsStringSync('user file');
  return (assets: assets, source: source, manifest: manifest);
}

Map<String, String> _snapshot(Directory d) => {
  for (final f in d.listSync().whereType<File>())
    f.uri.pathSegments.last: sha256.convert(f.readAsBytesSync()).toString(),
};

void main() {
  test('installs verified files and nothing else', () async {
    final s = await _setup();
    File(_path(s.source, 'encoder.int8.onnx')).writeAsBytesSync(_encoder);
    File(_path(s.source, 'head.onnx')).writeAsBytesSync(_head);
    File(_path(s.source, 'other.onnx')).writeAsBytesSync([1, 2, 3]);
    final out = _Sink();
    expect(
      await installModels(s.source.path, manifestPath: s.manifest, out: out, err: _Sink()),
      0,
    );
    expect(File(_path(s.assets, 'encoder.int8.onnx')).readAsBytesSync(), _encoder);
    expect(File(_path(s.assets, 'head.onnx')).readAsBytesSync(), _head);
    expect(File(_path(s.assets, 'keep.txt')).readAsStringSync(), 'user file');
    expect(
      _snapshot(s.assets).keys.toSet(),
      {'visual_model_manifest.json', 'keep.txt', 'encoder.int8.onnx', 'head.onnx'},
    );
    // Running again is a no-op.
    final again = _Sink();
    expect(
      await installModels(s.source.path, manifestPath: s.manifest, out: again, err: _Sink()),
      0,
    );
    expect(again.lines.where((l) => l.startsWith('already installed')), hasLength(2));
  });

  test('a missing file fails and writes nothing', () async {
    final s = await _setup();
    File(_path(s.source, 'encoder.int8.onnx')).writeAsBytesSync(_encoder);
    final before = _snapshot(s.assets);
    final err = _Sink();
    expect(
      await installModels(s.source.path, manifestPath: s.manifest, out: _Sink(), err: err),
      1,
    );
    expect(err.lines.single, startsWith('Missing'));
    expect(_snapshot(s.assets), before);
  });

  test('a wrong SHA-256 or size fails and writes nothing', () async {
    final s = await _setup();
    final altered = Uint8List.fromList(_encoder)..[10] ^= 0xff;
    File(_path(s.source, 'encoder.int8.onnx')).writeAsBytesSync(altered);
    File(_path(s.source, 'head.onnx')).writeAsBytesSync(_head);
    final before = _snapshot(s.assets);
    final err = _Sink();
    expect(
      await installModels(s.source.path, manifestPath: s.manifest, out: _Sink(), err: err),
      1,
    );
    expect(err.lines.single, startsWith('SHA-256 mismatch'));
    expect(_snapshot(s.assets), before);

    File(_path(s.source, 'encoder.int8.onnx')).writeAsBytesSync(_encoder);
    File(_path(s.source, 'head.onnx')).writeAsBytesSync(_head.sublist(1));
    final err2 = _Sink();
    expect(
      await installModels(s.source.path, manifestPath: s.manifest, out: _Sink(), err: err2),
      1,
    );
    expect(err2.lines.single, startsWith('Size mismatch'));
    expect(_snapshot(s.assets), before);
  });

  test('refuses file names that could escape the assets folder', () async {
    final s = await _setup(encoderName: '../evil.onnx');
    final err = _Sink();
    expect(
      await installModels(s.source.path, manifestPath: s.manifest, out: _Sink(), err: err),
      1,
    );
    expect(err.lines.single, startsWith('Refusing'));
  });

  test('a missing source folder or manifest fails safely', () async {
    final s = await _setup();
    expect(
      await installModels(_path(s.source, 'nope'), manifestPath: s.manifest, out: _Sink(), err: _Sink()),
      1,
    );
    expect(
      await installModels(s.source.path, manifestPath: _path(s.assets, 'none.json'), out: _Sink(), err: _Sink()),
      1,
    );
  });
}
