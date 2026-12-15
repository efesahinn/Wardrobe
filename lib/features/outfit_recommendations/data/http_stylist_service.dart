import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../wardrobe/domain/clothing_item.dart';
import '../../weather/domain/weather.dart';
import '../domain/stylist_service.dart';

const _analysisUrl = String.fromEnvironment('WARDROBE_ANALYSIS_URL');
const _stylistUrl = String.fromEnvironment('WARDROBE_STYLIST_URL');
const _demoToken = String.fromEnvironment('WARDROBE_DEMO_TOKEN');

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
    this.timeout = const Duration(seconds: 20),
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
        wardrobe.isEmpty ||
        wardrobe.length > 100) {
      throw const FormatException('Invalid stylist request.');
    }
    final requestClient = client ?? http.Client();
    try {
      final response = await requestClient
          .post(
            endpoint,
            headers: {
              HttpHeaders.authorizationHeader: 'Bearer $demoToken',
              HttpHeaders.contentTypeHeader: 'application/json',
            },
            body: jsonEncode({
              'prompt': trimmed,
              'items': [
                for (final item in wardrobe)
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
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'AI Stylist request failed (${response.statusCode}).',
        );
      }
      return _parse(response.body, wardrobe);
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
        final categories = pieces.map((item) => item.category).toSet();
        final complete =
            categories.contains(ClothingCategory.shoes) &&
            (categories.contains(ClothingCategory.dresses) ||
                (categories.contains(ClothingCategory.tops) &&
                    categories.contains(ClothingCategory.bottoms)));
        final incompatible =
            categories.contains(ClothingCategory.dresses) &&
            (categories.contains(ClothingCategory.tops) ||
                categories.contains(ClothingCategory.bottoms));
        final signature = (ids.cast<String>().toList()..sort()).join('|');
        if (!complete || incompatible || !seen.add(signature)) {
          throw const FormatException('Invalid AI Stylist outfit.');
        }
        return StylistOutfit(List.unmodifiable(pieces), explanation);
      }),
    );
  }
}
