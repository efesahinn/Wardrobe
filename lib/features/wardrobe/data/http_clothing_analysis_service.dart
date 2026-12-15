import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
    this.timeout = const Duration(seconds: 60),
    this.maxImageBytes = 4 * 1024 * 1024,
  });

  final Uri endpoint;
  final String demoAccessToken;
  final http.Client? client;
  final Duration timeout;
  final int maxImageBytes;

  static const _responseKeys = {
    'category',
    'subcategory',
    'color',
    'style',
    'season',
  };

  void _diagnostic(String stage, {int? status, String? code, int? elapsedMs}) {
    if (!kDebugMode) return;
    final safeCode = code != null && RegExp(r'^[a-z_]{1,64}$').hasMatch(code)
        ? code
        : 'unrecognized';
    debugPrint(
      'wardrobe_analysis stage=$stage'
      '${status == null ? '' : ' status=$status'}'
      '${code == null ? '' : ' code=$safeCode'}'
      '${elapsedMs == null ? '' : ' elapsedMs=$elapsedMs'}',
    );
  }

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
    final mimeType = _mimeTypeFor(bytes);
    if (mimeType == null) {
      throw const FormatException('Unsupported image type.');
    }

    final requestClient = client ?? http.Client();
    final stopwatch = Stopwatch()..start();
    try {
      final http.Response response;
      try {
        response = await requestClient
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
      } on TimeoutException {
        _diagnostic('timeout', elapsedMs: stopwatch.elapsedMilliseconds);
        rethrow;
      } on SocketException {
        _diagnostic('connection', elapsedMs: stopwatch.elapsedMilliseconds);
        rethrow;
      } on http.ClientException {
        _diagnostic('connection', elapsedMs: stopwatch.elapsedMilliseconds);
        rethrow;
      }
      String? workerError;
      if (response.statusCode != HttpStatus.ok) {
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map<String, dynamic> && decoded['error'] is String) {
            workerError = decoded['error'] as String;
          }
        } on FormatException {
          // A malformed error response still reports its HTTP status.
        }
        _diagnostic(
          'http',
          status: response.statusCode,
          code: workerError,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
        throw HttpException(
          'Clothing analysis failed with status ${response.statusCode}.',
        );
      }
      _diagnostic(
        'http',
        status: response.statusCode,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
      try {
        return _parseSuggestion(response.body);
      } on FormatException {
        _diagnostic('metadata_parse', elapsedMs: stopwatch.elapsedMilliseconds);
        rethrow;
      }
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
        decoded.length != _responseKeys.length ||
        decoded.keys.any((key) => !_responseKeys.contains(key))) {
      throw const FormatException('Invalid analysis response.');
    }

    final category = _enumByName(ClothingCategory.values, decoded['category']);
    final season = _enumByName(ClothingSeason.values, decoded['season']);
    final color = _metadataText(
      decoded['color'],
      ClothingMetadataRules.maxColorLength,
    );
    if (category == null || season == null || color == null) {
      throw const FormatException('Invalid analysis metadata.');
    }

    return ClothingAnalysisSuggestion(
      category: category,
      subcategory: _metadataText(
        decoded['subcategory'],
        ClothingMetadataRules.maxOptionalTextLength,
      ),
      color: color,
      style: _metadataText(
        decoded['style'],
        ClothingMetadataRules.maxOptionalTextLength,
      ),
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

  String? _metadataText(Object? value, int maxLength) {
    if (value is! String) {
      throw const FormatException('Invalid analysis metadata.');
    }
    final normalized = ClothingMetadataRules.normalizedOptionalText(value);
    if (normalized != null && normalized.length > maxLength) {
      throw const FormatException('Invalid analysis metadata.');
    }
    return normalized;
  }

  String? _mimeTypeFor(List<int> bytes) {
    bool matches(List<int> signature, [int offset = 0]) {
      if (bytes.length < offset + signature.length) return false;
      for (var index = 0; index < signature.length; index++) {
        if (bytes[offset + index] != signature[index]) return false;
      }
      return true;
    }

    String brandAt(int offset) => bytes.length >= offset + 4
        ? String.fromCharCodes(bytes.sublist(offset, offset + 4))
        : '';

    if (matches([0xff, 0xd8, 0xff])) return 'image/jpeg';
    if (matches([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
      return 'image/png';
    }
    if (brandAt(0) == 'RIFF' && brandAt(8) == 'WEBP') {
      return 'image/webp';
    }
    if (brandAt(4) == 'ftyp') {
      final brands = [brandAt(8)];
      for (
        var offset = 16;
        offset + 4 <= bytes.length && offset < 64;
        offset += 4
      ) {
        brands.add(brandAt(offset));
      }
      if (brands.any(const ['heic', 'heix', 'hevc', 'hevx'].contains)) {
        return 'image/heic';
      }
      if (brands.any(const ['mif1', 'msf1', 'heif', 'heis'].contains)) {
        return 'image/heif';
      }
    }
    return null;
  }
}
