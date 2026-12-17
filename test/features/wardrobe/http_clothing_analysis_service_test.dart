import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wardrobe_plus/core/network/ai_failure.dart';
import 'package:wardrobe_plus/features/wardrobe/data/http_clothing_analysis_service.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_analysis_service.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';

void main() {
  late Directory temporaryDirectory;
  late File image;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'wardrobe-analysis-test-',
    );
    image = File('${temporaryDirectory.path}${Platform.pathSeparator}item.jpg');
    await image.writeAsBytes([0xff, 0xd8, 0xff, 0xd9]);
  });

  tearDown(() async {
    if (temporaryDirectory.existsSync()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('posts an authorized image and validates supported metadata', () async {
    late http.Request captured;
    final service = HttpClothingAnalysisService(
      endpoint: Uri.parse('https://worker.example/analyze'),
      demoAccessToken: 'demo-token',
      client: MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({
            'category': 'tops',
            'subcategory': '  T-shirt  ',
            'color': '  Navy  ',
            'style': '  Casual  ',
            'season': 'summer',
          }),
          200,
        );
      }),
    );

    final suggestion = await service.analyze(image.path);
    expect(await image.readAsBytes(), [0xff, 0xd8, 0xff, 0xd9]);

    expect(
      captured.headers[HttpHeaders.authorizationHeader],
      'Bearer demo-token',
    );
    expect(
      captured.headers[HttpHeaders.contentTypeHeader],
      startsWith('application/json'),
    );
    final requestBody = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(requestBody['mimeType'], 'image/jpeg');
    expect(
      base64Decode(requestBody['imageBase64'] as String),
      image.readAsBytesSync(),
    );
    expect(requestBody.containsKey('size'), isFalse);
    expect(suggestion.category, ClothingCategory.tops);
    expect(suggestion.subcategory, 'T-shirt');
    expect(suggestion.color, 'Navy');
    expect(suggestion.style, 'Casual');
    expect(suggestion.season, ClothingSeason.summer);
  });

  test(
    'uses image signature when picker filename has a different extension',
    () async {
      await image.writeAsBytes([
        0x89,
        0x50,
        0x4e,
        0x47,
        0x0d,
        0x0a,
        0x1a,
        0x0a,
      ]);
      late http.Request captured;
      final service = HttpClothingAnalysisService(
        endpoint: Uri.parse('https://worker.example/analyze'),
        demoAccessToken: 'demo-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'category': 'tops',
              'subcategory': 'T-shirt',
              'color': 'Blue',
              'style': 'Casual',
              'season': 'summer',
            }),
            200,
          );
        }),
      );

      await service.analyze(image.path);
      expect((jsonDecode(captured.body) as Map)['mimeType'], 'image/png');
    },
  );

  test('rejects out-of-contract responses including inferred size', () async {
    final service = HttpClothingAnalysisService(
      endpoint: Uri.parse('https://worker.example/analyze'),
      demoAccessToken: 'demo-token',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'category': 'tops',
            'subcategory': 'T-shirt',
            'color': 'Blue',
            'style': 'Casual',
            'season': 'summer',
            'size': 'M',
          }),
          200,
        ),
      ),
    );

    await expectLater(service.analyze(image.path), throwsFormatException);
  });

  test('validates required metadata keys and normalized text limits', () async {
    final metadata = {
      'category': 'accessories',
      'subcategory': ' ',
      'color': 'Blue',
      'style': ' ${'x' * 40} ',
      'season': 'allSeasons',
    };
    var response = metadata;
    final service = HttpClothingAnalysisService(
      endpoint: Uri.parse('https://worker.example/analyze'),
      demoAccessToken: 'demo-token',
      client: MockClient((_) async => http.Response(jsonEncode(response), 200)),
    );

    final suggestion = await service.analyze(image.path);
    expect(suggestion.category, ClothingCategory.accessories);
    expect(suggestion.season, ClothingSeason.allSeasons);
    expect(suggestion.subcategory, isNull);
    expect(suggestion.style, 'x' * 40);

    for (final invalid in [
      {...metadata}..remove('subcategory'),
      {...metadata, 'color': ' '},
      {...metadata, 'style': 'x' * 41},
    ]) {
      response = invalid;
      await expectLater(service.analyze(image.path), throwsFormatException);
    }
  });

  test('rejects oversized images before making a backend request', () async {
    var requests = 0;
    await image.writeAsBytes(List.filled(17, 0));
    final service = HttpClothingAnalysisService(
      endpoint: Uri.parse('https://worker.example/analyze'),
      demoAccessToken: 'demo-token',
      maxImageBytes: 16,
      client: MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );

    await expectLater(service.analyze(image.path), throwsFormatException);
    expect(requests, 0);
  });

  test('classifies Worker quota errors for manual recovery', () async {
    final service = HttpClothingAnalysisService(
      endpoint: Uri.parse('https://worker.example/analyze'),
      demoAccessToken: 'demo-token',
      client: MockClient(
        (_) async => http.Response('{"error":"upstream_quota_exceeded"}', 503),
      ),
    );
    await expectLater(
      service.analyze(image.path),
      throwsA(
        isA<AiHttpException>().having(
          (error) => error.kind,
          'kind',
          AiFailureKind.quota,
        ),
      ),
    );
  });

  test(
    'missing or insecure runtime configuration keeps analysis unavailable',
    () {
      expect(
        configuredClothingAnalysisService(),
        isA<UnavailableClothingAnalysisService>(),
      );
      expect(
        configuredClothingAnalysisService(
          endpoint: 'http://worker.example/analyze',
          demoAccessToken: 'demo-token',
        ),
        isA<UnavailableClothingAnalysisService>(),
      );
      expect(
        configuredClothingAnalysisService(
          endpoint: 'http://localhost:8787/analyze',
          demoAccessToken: 'demo-token',
        ).requiresPhotoUploadConsent,
        isTrue,
      );
    },
  );
}
