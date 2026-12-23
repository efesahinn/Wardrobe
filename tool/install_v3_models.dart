// Installs the Smart Generate v3 model files into assets/ml/v3/.
//
//   dart run tool/install_v3_models.dart <directory with the exported files>
//   e.g. dart run tool/install_v3_models.dart ../Wardrobe-visual/ml/visual/artifacts/onnx/v3
//
// Safety:
// * Only the two files named in assets/ml/v3/visual_model_manifest.json are
//   written, and only next to that manifest. Nothing else is created,
//   modified or deleted.
// * Every source file must exist and match the manifest's byte size and
//   SHA-256 before anything is written. On any mismatch the script exits with
//   code 1 and the assets folder is left as it was.
// * Each file is copied to a temporary `.part` name, verified again, then
//   renamed into place.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

const defaultManifestPath = 'assets/ml/v3/visual_model_manifest.json';
const _schema = 'wardrobe-visual-model-manifest/1';

Future<String> _sha256Of(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

String _join(String directory, String name) =>
    '$directory${Platform.pathSeparator}$name';

/// Returns 0 on success and 1 on any failure (after which the target folder
/// is unchanged, apart from files that were already correctly installed).
Future<int> installModels(
  String sourceDirectory, {
  String manifestPath = defaultManifestPath,
  IOSink? out,
  IOSink? err,
}) async {
  final log = out ?? stdout;
  final error = err ?? stderr;
  final manifestFile = File(manifestPath);
  if (!manifestFile.existsSync()) {
    error.writeln('Run from the Flutter project root ($manifestPath not found).');
    return 1;
  }
  final List<({String name, int bytes, String sha})> wanted;
  try {
    final manifest =
        jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
    if (manifest['schema'] != _schema) {
      error.writeln('Unsupported manifest schema.');
      return 1;
    }
    wanted = [
      for (final key in ['encoder', 'head'])
        (
          name: (manifest[key] as Map)['file'] as String,
          bytes: (manifest[key] as Map)['bytes'] as int,
          sha: (manifest[key] as Map)['sha256'] as String,
        ),
    ];
  } catch (e) {
    error.writeln('Invalid manifest: $e');
    return 1;
  }
  final safeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*\.onnx$');
  for (final w in wanted) {
    if (!safeName.hasMatch(w.name)) {
      error.writeln('Refusing unexpected file name ${w.name}.');
      return 1;
    }
  }
  if (!Directory(sourceDirectory).existsSync()) {
    error.writeln('Source folder not found: $sourceDirectory');
    return 1;
  }

  // 1. Verify every source before touching the assets folder.
  for (final w in wanted) {
    final file = File(_join(sourceDirectory, w.name));
    if (!file.existsSync()) {
      error.writeln('Missing ${file.path}');
      return 1;
    }
    final length = await file.length();
    if (length != w.bytes) {
      error.writeln('Size mismatch for ${w.name}: $length != ${w.bytes}');
      return 1;
    }
    final digest = await _sha256Of(file);
    if (digest != w.sha) {
      error.writeln('SHA-256 mismatch for ${w.name}: $digest');
      return 1;
    }
    log.writeln('verified ${w.name} ($length bytes, $digest)');
  }

  // 2. Copy via a temporary file, verify, then rename into place.
  final target = manifestFile.parent.path;
  for (final w in wanted) {
    final destination = File(_join(target, w.name));
    if (destination.existsSync() &&
        await destination.length() == w.bytes &&
        await _sha256Of(destination) == w.sha) {
      log.writeln('already installed ${w.name}');
      continue;
    }
    final temporary = File('${destination.path}.part');
    try {
      await File(_join(sourceDirectory, w.name)).copy(temporary.path);
      if (await _sha256Of(temporary) != w.sha) {
        error.writeln('Copy of ${w.name} did not verify; not installed.');
        return 1;
      }
      await temporary.rename(destination.path);
    } on FileSystemException catch (e) {
      error.writeln('Could not install ${w.name}: ${e.message}');
      return 1;
    } finally {
      if (temporary.existsSync()) await temporary.delete();
    }
    log.writeln('installed ${destination.path}');
  }
  log.writeln('Smart Generate v3 model files are installed. Rebuild the app.');
  return 0;
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln(
      'usage: dart run tool/install_v3_models.dart <source directory>',
    );
    exit(2);
  }
  exit(await installModels(args.single));
}
