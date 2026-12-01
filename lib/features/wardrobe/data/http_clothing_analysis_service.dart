import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../domain/clothing_analysis_service.dart';
import '../domain/clothing_item.dart';
import '../domain/clothing_metadata.dart';

const _analysisUrl = String.fromEnvironment('WARDROBE_ANALYSIS_URL');
const _demoAccessToken = String.fromEnvironment('WARDROBE_DEMO_TOKEN');

ClothingAnalysisService configuredClothingAnalysisService({
  String endpoint = _analysisUrl,
  String demoAccessToken = _demoAccessToken,
  http.Client? client,
}) {
  final uri = Uri.tryParse(endpoint);
  final secureEndpoint =
      uri != null &&
      (uri.scheme == 'https' ||
          (uri.scheme == 'http' &&
              (uri.host == 'localhost' || uri.host == '127.0.0.1')));
  if (!secureEndpoint || demoAccessToken.trim().isEmpty) {
    return const UnavailableClothingAnalysisService();
  }
  return HttpClothingAnalysisService(
    endpoint: uri,
    demoAccessToken: demoAccessToken.trim(),
    client: client,
  );
}

class HttpClothingAnalysisService implements ClothingAnalysisService {
  HttpClothingAnalysisService({
    required this.endpoint,
    required this.demoAccessToken,
    this.client,
    this.timeout = const Duration(seconds: 15),
    this.maxImageBytes = 4 * 1024 * 1024,
  });

  final Uri endpoint;
  final String demoAccessToken;
  final http.Client? client;
  final Duration timeout;
  final int maxImageBytes;

  static const _allowedResponseKeys = {
    'category',
    'subcategory',
    'color',
    'style',
    'season',
  };

  @override
  bool get isDevelopmentStub => false;

  @override
  bool get requiresPhotoUploadConsent => true;

  @override
  Future<ClothingAnalysisSuggestion> analyze(String imagePath) async {
    final image = File(imagePath);
    final bytes = await image.readAsBytes();
    if (bytes.isEmpty || bytes.length > maxImageBytes) {
      throw const FormatException('Unsupported image size.');
    }
    final mimeType = _mimeTypeFor(imagePath);
    if (mimeType == null) {
      throw const FormatException('Unsupported image type.');
    }

    final requestClient = client ?? http.Client();
    try {
      final response = await requestClient
          .post(
            endpoint,
            headers: {
              HttpHeaders.authorizationHeader: 'Bearer $demoAccessToken',
              HttpHeaders.contentTypeHeader: 'application/json',
            },
            body: jsonEncode({
              'imageBase64': base64Encode(bytes),
              'mimeType': mimeType,
            }),
          )
          .timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Clothing analysis failed with status ${response.statusCode}.',
        );
      }
      return _parseSuggestion(response.body);
    } finally {
      if (client == null) requestClient.close();
    }
  }

  ClothingAnalysisSuggestion _parseSuggestion(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const FormatException('Invalid analysis response.');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.keys.any((key) => !_allowedResponseKeys.contains(key))) {
      throw const FormatException('Invalid analysis response.');
    }

    final category = _enumByName(ClothingCategory.values, decoded['category']);
    final season = _enumByName(ClothingSeason.values, decoded['season']);
    final color = _requiredText(decoded['color']);
    final subcategory = _optionalText(decoded['subcategory'], 'Subcategory');
    final style = _optionalText(decoded['style'], 'Style');
    if (category == null ||
        season == null ||
        color == null ||
        color.length > ClothingMetadataRules.maxColorLength) {
      throw const FormatException('Invalid analysis metadata.');
    }

    return ClothingAnalysisSuggestion(
      category: category,
      subcategory: subcategory,
      color: color,
      style: style,
      season: season,
    );
  }

  T? _enumByName<T extends Enum>(Iterable<T> values, Object? value) {
    if (value is! String) return null;
    for (final option in values) {
      if (option.name == value) return option;
    }
    return null;
  }

  String? _requiredText(Object? value) {
    if (value is! String) return null;
    final normalized = value.trim();
    return normalized.isEmpty ? null : normalized;
  }

  String? _optionalText(Object? value, String fieldName) {
    if (value is! String) {
      throw const FormatException('Invalid analysis metadata.');
    }
    if (ClothingMetadataRules.validateOptionalText(value, fieldName) != null) {
      throw const FormatException('Invalid analysis metadata.');
    }
    return ClothingMetadataRules.normalizedOptionalText(value);
  }

  String? _mimeTypeFor(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic')) return 'image/heic';
    if (lower.endsWith('.heif')) return 'image/heif';
    return null;
  }
}
