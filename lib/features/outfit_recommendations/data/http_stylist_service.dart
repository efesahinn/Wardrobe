import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../../core/network/ai_failure.dart';
import '../../wardrobe/domain/clothing_item.dart';
import '../../weather/domain/weather.dart';
import '../domain/stylist_service.dart';
import '../domain/outfit_engine.dart';

const _analysisUrl = String.fromEnvironment('WARDROBE_ANALYSIS_URL');
const _stylistUrl = String.fromEnvironment('WARDROBE_STYLIST_URL');
const _demoToken = String.fromEnvironment('WARDROBE_DEMO_TOKEN');

// The demo Worker accepts at most 100 item *metadata* records, not photos.
// For larger wardrobes keep a deterministic, category-balanced sample so the
// service remains usable without increasing the server-side request limit.
const _maxStylistItems = 100;
const _stylistCategoryQuotas = <ClothingCategory, int>{
  ClothingCategory.tops: 30,
  ClothingCategory.bottoms: 25,
  ClothingCategory.dresses: 12,
  ClothingCategory.shoes: 18,
  ClothingCategory.outerwear: 12,
  ClothingCategory.accessories: 3,
};

List<ClothingItem> _selectStylistItems(List<ClothingItem> wardrobe) {
  if (wardrobe.length <= _maxStylistItems) return wardrobe;
  final selected = <ClothingItem>[];
  final used = <String>{};

  // Evenly sample each category, rather than taking the first 100 imported
  // items (which might all belong to the first demo collection).
  for (final entry in _stylistCategoryQuotas.entries) {
    final group = wardrobe
        .where((item) => item.category == entry.key)
        .toList();
    final count = group.length < entry.value ? group.length : entry.value;
    for (var index = 0; index < count; index++) {
      final item = group[((index + 0.5) * group.length / count).floor()];
      if (used.add(item.id)) selected.add(item);
    }
  }
  // If a category has too few items, use the remaining capacity.
  for (final item in wardrobe) {
    if (selected.length >= _maxStylistItems) break;
    if (used.add(item.id)) selected.add(item);
  }
  return List.unmodifiable(selected);
}

StylistService configuredStylistService({
  String analysisUrl = _analysisUrl,
  String stylistUrl = _stylistUrl,
  String demoToken = _demoToken,
  http.Client? client,
}) {
  final analysis = Uri.tryParse(analysisUrl);
  final endpoint = stylistUrl.isNotEmpty
      ? Uri.tryParse(stylistUrl)
      : analysis?.replace(path: '/stylist');
  final secure =
      endpoint != null &&
      (endpoint.scheme == 'https' ||
          (endpoint.scheme == 'http' &&
              (endpoint.host == 'localhost' || endpoint.host == '127.0.0.1')));
  if (!secure || endpoint.path != '/stylist' || demoToken.trim().isEmpty) {
    return const UnavailableStylistService();
  }
  return HttpStylistService(
    endpoint: endpoint,
    demoToken: demoToken.trim(),
    client: client,
  );
}

class HttpStylistService implements StylistService {
  HttpStylistService({
    required this.endpoint,
    required this.demoToken,
    this.client,
    this.timeout = const Duration(seconds: 25),
  });

  final Uri endpoint;
  final String demoToken;
  final http.Client? client;
  final Duration timeout;

  @override
  bool get isAvailable => true;

  @override
  Future<List<StylistOutfit>> recommend({
    required String prompt,
    required List<ClothingItem> wardrobe,
    CurrentWeather? weather,
  }) async {
    final trimmed = prompt.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 600 ||
        wardrobe.isEmpty) {
      throw const FormatException('Invalid stylist request.');
    }
    final requestWardrobe = _selectStylistItems(wardrobe);
    final requestClient = client ?? http.Client();
    final stopwatch = Stopwatch()..start();
    try {
      final http.Response response;
      try {
        response = await requestClient
            .post(
              endpoint,
              headers: {
                HttpHeaders.authorizationHeader: 'Bearer $demoToken',
                HttpHeaders.contentTypeHeader: 'application/json',
              },
              body: jsonEncode({
                'prompt': trimmed,
                'items': [
                  for (final item in requestWardrobe)
                    {
                      'id': item.id,
                      'category': item.category.name,
                      'color': item.color,
                      'season': item.season.name,
                      'subcategory': item.subcategory ?? '',
                      'style': item.style ?? '',
                    },
                ],
                'weather': weather == null
                    ? null
                    : {
                        'temperatureC': weather.temperatureC,
                        'precipitationMm': weather.precipitationMm,
                        'weatherCode': weather.weatherCode,
                      },
              }),
            )
            .timeout(timeout);
      } on TimeoutException {
        logAiFailure(
          'stylist',
          AiFailureKind.timeout,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
        rethrow;
      } on SocketException {
        logAiFailure(
          'stylist',
          AiFailureKind.network,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
        rethrow;
      } on http.ClientException {
        logAiFailure(
          'stylist',
          AiFailureKind.network,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
        rethrow;
      }
      if (response.statusCode != HttpStatus.ok) {
        final failure = AiHttpException.fromResponse(
          response.statusCode,
          response.body,
        );
        logAiFailure(
          'stylist',
          failure.kind,
          statusCode: failure.statusCode,
          workerCode: failure.workerCode,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
        throw failure;
      }
      try {
        final outfits = _parse(response.body, requestWardrobe);
        logAiCompletion('stylist', stopwatch.elapsedMilliseconds);
        return outfits;
      } on FormatException catch (error) {
        logAiFailure(
          'stylist',
          error.message == 'Invalid AI Stylist outfit.'
              ? AiFailureKind.invalidMetadata
              : AiFailureKind.invalidResponse,
          statusCode: response.statusCode,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
        rethrow;
      }
    } finally {
      if (client == null) requestClient.close();
    }
  }

  List<StylistOutfit> _parse(String body, List<ClothingItem> wardrobe) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const FormatException('Invalid AI Stylist response.');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.length != 1 ||
        decoded['outfits'] is! List) {
      throw const FormatException('Invalid AI Stylist response.');
    }
    final raw = decoded['outfits'] as List;
    if (raw.length > 3) {
      throw const FormatException('Invalid AI Stylist response.');
    }
    final owned = {for (final item in wardrobe) item.id: item};
    final seen = <String>{};
    return List.unmodifiable(
      raw.map((entry) {
        if (entry is! Map<String, dynamic> ||
            entry.length != 2 ||
            entry['itemIds'] is! List ||
            entry['explanation'] is! String) {
          throw const FormatException('Invalid AI Stylist outfit.');
        }
        final ids = entry['itemIds'] as List;
        final explanation = (entry['explanation'] as String).trim();
        if (ids.length < 2 ||
            ids.length > 5 ||
            explanation.isEmpty ||
            explanation.length > 160 ||
            ids.any((id) => id is! String || !owned.containsKey(id)) ||
            ids.toSet().length != ids.length) {
          throw const FormatException('Invalid AI Stylist outfit.');
        }
        final pieces = ids.cast<String>().map((id) => owned[id]!).toList();
        final signature = (ids.cast<String>().toList()..sort()).join('|');
        if (!isCompleteOutfit(pieces) || !seen.add(signature)) {
          throw const FormatException('Invalid AI Stylist outfit.');
        }
        return StylistOutfit(List.unmodifiable(pieces), explanation);
      }),
    );
  }
}
