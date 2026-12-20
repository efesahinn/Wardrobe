// Python-vs-Dart parity check and on-device-style latency benchmark.
//
// Usage (from ml/dart_reference):
//   dart run bin/parity_check.dart [--model PATH] [--examples PATH] [--out PATH]
//
// Exits non-zero if any example differs from the Python expectation by more
// than the file's tolerance, or if a normalized attribute differs at all.
import 'dart:convert';
import 'dart:io';

import 'package:wardrobe_ml_reference/compatibility_scorer.dart';

void main(List<String> args) {
  final options = _parse(args);
  final modelFile = File(options['model'] ?? '../artifacts/model_v1.json');
  final examplesFile = File(options['examples'] ?? '../artifacts/parity_examples.json');

  final loadWatch = Stopwatch()..start();
  final model = CompatibilityModel.fromJson(
    jsonDecode(modelFile.readAsStringSync()) as Map<String, dynamic>,
  );
  loadWatch.stop();

  final parity = jsonDecode(examplesFile.readAsStringSync()) as Map<String, dynamic>;
  if (parity['model_version'] != model.modelVersion) {
    stderr.writeln('model_version mismatch between model and parity file');
    exit(1);
  }
  final tolerance = (parity['tolerance'] as num).toDouble();
  var failures = 0;
  var maxDiff = 0.0;
  var checked = 0;
  for (final raw in parity['examples'] as List<dynamic>) {
    final example = raw as Map<String, dynamic>;
    final items = [
      for (final i in example['items'] as List<dynamic>) _item(i as Map<String, dynamic>),
    ];
    final expected = example['expected'] as Map<String, dynamic>;
    final result = model.score(items);
    checked++;
    if (expected.containsKey('error')) {
      if (result != null) {
        failures++;
        stderr.writeln('${example['id']}: expected no score, got ${result.score}');
      }
      continue;
    }
    if (result == null) {
      failures++;
      stderr.writeln('${example['id']}: expected a score, got null');
      continue;
    }
    final expectedItems = expected['normalized'] as List<dynamic>;
    final actualItems = [for (final x in result.items) x.toJson()];
    if (jsonEncode(expectedItems) != jsonEncode(actualItems)) {
      failures++;
      stderr.writeln('${example['id']}: normalization differs\n  py: $expectedItems\n  dart: $actualItems');
    }
    final features = expected['features'] as Map<String, dynamic>;
    for (var i = 0; i < model.featureOrder.length; i++) {
      final diff = ((features[model.featureOrder[i]] as num).toDouble() - result.features[i]).abs();
      if (diff > maxDiff) maxDiff = diff;
      if (diff > tolerance) {
        failures++;
        stderr.writeln('${example['id']}: feature ${model.featureOrder[i]} differs by $diff');
      }
    }
    for (final key in ['logit', 'score']) {
      final value = key == 'logit' ? result.logit : result.score;
      final diff = ((expected[key] as num).toDouble() - value).abs();
      if (diff > maxDiff) maxDiff = diff;
      if (diff > tolerance) {
        failures++;
        stderr.writeln('${example['id']}: $key differs by $diff');
      }
    }
  }

  final latency = _benchmark(model, parity['examples'] as List<dynamic>);
  final summary = {
    'examples_checked': checked,
    'failures': failures,
    'max_abs_difference': maxDiff,
    'tolerance': tolerance,
    'model_load_ms': loadWatch.elapsedMicroseconds / 1000,
    'model_bytes': modelFile.lengthSync(),
    ...latency,
    'dart_version': Platform.version,
    'runtime': Platform.executable.toLowerCase().endsWith('dart.exe') ||
            Platform.executable.toLowerCase().endsWith('dart')
        ? 'dart_vm_jit'
        : 'aot_executable',
  };
  final encoded = const JsonEncoder.withIndent('  ').convert(summary);
  stdout.writeln(encoded);
  if (options['out'] != null) File(options['out']!).writeAsStringSync('$encoded\n');
  exit(failures == 0 ? 0 : 1);
}

CompatibilityItem _item(Map<String, dynamic> raw) => CompatibilityItem(
  category: raw['category'] as String,
  color: raw['color'] as String?,
  style: raw['style'] as String?,
  subcategory: raw['subcategory'] as String?,
  name: raw['name'] as String?,
);

/// 12 tops x 8 bottoms x 6 shoes x (4 outerwear + none) = 2,880 candidates,
/// the shortlist size proposed in the research report.
Map<String, Object> _benchmark(CompatibilityModel model, List<dynamic> examples) {
  final pools = <String, List<CompatibilityItem>>{};
  final seen = <String>{};
  for (final raw in examples) {
    for (final i in (raw as Map<String, dynamic>)['items'] as List<dynamic>) {
      final map = i as Map<String, dynamic>;
      final key = jsonEncode(map);
      if (seen.add(key)) pools.putIfAbsent(map['category'] as String, () => []).add(_item(map));
    }
  }
  List<CompatibilityItem> take(String category, int n) => (pools[category] ?? []).take(n).toList();
  final tops = take('tops', 12);
  final bottoms = take('bottoms', 8);
  final shoes = take('shoes', 6);
  final outer = take('outerwear', 4);
  final combos = <List<CompatibilityItem>>[];
  for (final t in tops) {
    for (final b in bottoms) {
      for (final s in shoes) {
        combos.add([t, b, s]);
        for (final o in outer) {
          combos.add([t, b, s, o]);
        }
      }
    }
  }
  final cache = <CompatibilityItem, NormalizedItem>{};
  double best(void Function() body) {
    var bestMs = double.infinity;
    for (var run = 0; run < 7; run++) {
      final watch = Stopwatch()..start();
      body();
      watch.stop();
      final ms = watch.elapsedMicroseconds / 1000;
      if (run > 1 && ms < bestMs) bestMs = ms; // first two runs are warm-up
    }
    return bestMs;
  }

  final raw = best(() {
    for (final combo in combos) {
      model.score(combo);
    }
  });
  final cached = best(() {
    for (final combo in combos) {
      model.scoreNormalized([for (final item in combo) cache.putIfAbsent(item, () => model.normalize(item))]);
    }
  });
  return {
    'benchmark_candidates': combos.length,
    'benchmark_total_ms': raw,
    'benchmark_per_outfit_us': raw * 1000 / combos.length,
    'benchmark_cached_normalization_total_ms': cached,
    'benchmark_cached_normalization_per_outfit_us': cached * 1000 / combos.length,
  };
}

Map<String, String> _parse(List<String> args) {
  final out = <String, String>{};
  for (var i = 0; i + 1 < args.length; i += 2) {
    if (!args[i].startsWith('--')) {
      stderr.writeln('unexpected argument ${args[i]}');
      exit(64);
    }
    out[args[i].substring(2)] = args[i + 1];
  }
  return out;
}
