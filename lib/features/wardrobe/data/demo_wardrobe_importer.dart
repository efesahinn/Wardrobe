import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/clothing_item.dart';
import '../domain/clothing_metadata.dart';
import '../domain/wardrobe_repository.dart';

class DemoImportResult {
  const DemoImportResult(this.imported, this.skipped, this.failures);

  final int imported;
  final int skipped;
  final List<String> failures;
}

enum DemoWardrobeCollection { menswear, womenswear }

/// Imports bundled samples through the same repository/photo path as user items.
class DemoWardrobeImporter {
  DemoWardrobeImporter({
    required this.repository,
    AssetBundle? assets,
    Future<Directory> Function()? temporaryDirectory,
    this.collection = DemoWardrobeCollection.menswear,
  }) : _assets = assets ?? rootBundle,
       _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  final WardrobeRepository repository;
  final DemoWardrobeCollection collection;
  final AssetBundle _assets;
  final Future<Directory> Function() _temporaryDirectory;

  String get _assetRoot => switch (collection) {
    DemoWardrobeCollection.menswear => 'assets/demo_wardrobe/',
    DemoWardrobeCollection.womenswear => 'assets/demo_wardrobe_women/',
  };
  static final _imageName = RegExp(r'^[a-zA-Z0-9_-]+\.png$');
  static const _pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

  Future<DemoImportResult> import() async {
    final decoded = jsonDecode(
      await _assets.loadString('${_assetRoot}demo_items.json'),
    );
    if (decoded is! List) {
      throw const FormatException('Demo wardrobe list is invalid.');
    }

    final existing = (await repository.getAll())
        .map((item) => item.sourceId)
        .whereType<String>()
        .toSet();
    final seen = <String>{};
    final failures = <String>[];
    var imported = 0;
    var skipped = 0;
    Directory? temporary;
    try {
      for (var index = 0; index < decoded.length; index++) {
        final entry = decoded[index];
        try {
          if (entry is! Map<String, dynamic>) {
            throw const FormatException('Entry is not an object.');
          }
          final id = _required(entry, 'id');
          final validId = switch (collection) {
            DemoWardrobeCollection.menswear => RegExp(r'^demo_\d{2}$'),
            DemoWardrobeCollection.womenswear => RegExp(r'^women_\d{3}$'),
          };
          if (!validId.hasMatch(id) || !seen.add(id)) {
            throw const FormatException('Invalid or repeated demo ID.');
          }
          final sourceId = 'demo:$id';
          if (existing.contains(sourceId)) {
            skipped++;
            continue;
          }
          final image = _required(entry, 'image');
          if (!_imageName.hasMatch(image)) {
            throw const FormatException('Invalid image asset name.');
          }
          final category = ClothingCategory.values.byName(
            _required(entry, 'category'),
          );
          final season = entry.containsKey('season')
              ? ClothingSeason.values.byName(_required(entry, 'season'))
              : ClothingSeason.allSeasons;
          final style = entry.containsKey('style')
              ? _required(entry, 'style')
              : null;
          final item = ClothingMetadataRules.validateItem(
            ClothingItem(
              id: sourceId,
              name: _required(entry, 'name'),
              category: category,
              color: _required(entry, 'color'),
              subcategory: _required(entry, 'subcategory'),
              season: season,
              style: style,
            ),
          );
          final bytes = (await _assets.load('$_assetRoot$image')).buffer
              .asUint8List();
          if (bytes.length < _pngSignature.length ||
              !_pngSignature.asMap().entries.every(
                (part) => bytes[part.key] == part.value,
              )) {
            throw const FormatException('Image asset is not a PNG.');
          }
          temporary ??= await (await _temporaryDirectory()).createTemp(
            'wardrobe_demo_',
          );
          final photo = File(
            '${temporary.path}${Platform.pathSeparator}$image',
          );
          await photo.writeAsBytes(bytes, flush: true);
          await repository.create(
            name: item.name,
            category: item.category,
            color: item.color,
            season: item.season,
            subcategory: item.subcategory,
            style: item.style,
            imageReference: photo.path,
            sourceId: sourceId,
          );
          existing.add(sourceId);
          imported++;
        } catch (error) {
          failures.add('Item ${index + 1}: ${_message(error)}');
        }
      }
    } finally {
      try {
        if (temporary != null && await temporary.exists()) {
          await temporary.delete(recursive: true);
        }
      } catch (_) {
        // A temporary cleanup failure must not hide successfully saved items.
      }
    }
    return DemoImportResult(imported, skipped, List.unmodifiable(failures));
  }

  String _required(Map<String, dynamic> entry, String field) {
    final value = entry[field];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Missing $field.');
    }
    return value.trim();
  }

  String _message(Object error) {
    if (error is FormatException) return error.message;
    if (error is ArgumentError) return 'Invalid clothing metadata.';
    if (error is StateError) return error.message;
    return 'Could not read image or save clothing.';
  }
}
