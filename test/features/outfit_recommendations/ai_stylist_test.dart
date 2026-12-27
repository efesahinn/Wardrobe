import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wardrobe_plus/core/network/ai_failure.dart';
import 'package:wardrobe_plus/app.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/data/http_stylist_service.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/domain/stylist_service.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';

const wardrobe = [
  ClothingItem(
    id: 'top',
    name: 'Blue top',
    category: ClothingCategory.tops,
    color: 'Blue',
    season: ClothingSeason.summer,
    style: 'Casual',
  ),
  ClothingItem(
    id: 'bottom',
    name: 'Black jeans',
    category: ClothingCategory.bottoms,
    color: 'Black',
    season: ClothingSeason.allSeasons,
  ),
  ClothingItem(
    id: 'shoes',
    name: 'White shoes',
    category: ClothingCategory.shoes,
    color: 'White',
    season: ClothingSeason.allSeasons,
  ),
];

class _Weather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async => CurrentWeather(
    city: city,
    temperatureC: 24,
    apparentTemperatureC: 25,
    precipitationMm: 0,
    weatherCode: 1,
  );
  @override
  Future<List<WeatherCity>> searchCities(String query) async => [];
}

class _Stylist implements StylistService {
  int calls = 0;
  String? prompt;
  bool fail = false;
  List<ClothingItem>? outfitItems;
  @override
  bool get isAvailable => true;
  @override
  Future<List<StylistOutfit>> recommend({
    required String prompt,
    required List<ClothingItem> wardrobe,
    CurrentWeather? weather,
  }) async {
    calls++;
    this.prompt = prompt;
    if (fail) throw const FormatException('Invalid response');
    return [
      StylistOutfit(outfitItems ?? wardrobe, 'Rahat ve hava durumuna uygun.'),
    ];
  }
}

class _SlowStylist extends _Stylist {
  final pending = Completer<List<StylistOutfit>>();

  @override
  Future<List<StylistOutfit>> recommend({
    required String prompt,
    required List<ClothingItem> wardrobe,
    CurrentWeather? weather,
  }) {
    calls++;
    return pending.future;
  }
}

class _FailingStylist implements StylistService {
  _FailingStylist(this.failure);
  final AiHttpException failure;
  @override
  bool get isAvailable => true;
  @override
  Future<List<StylistOutfit>> recommend({
    required String prompt,
    required List<ClothingItem> wardrobe,
    CurrentWeather? weather,
  }) async => throw failure;
}

Future<void> _openOutfits(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Outfits'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('AI example is only a placeholder and empty prompt is rejected', (
    tester,
  ) async {
    final stylist = _Stylist();
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(initialItems: wardrobe),
        weatherService: _Weather(),
        stylistService: stylist,
      ),
    );
    await tester.pumpAndSettle();
    await _openOutfits(tester);
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(
      field.decoration!.hintText,
      "I'm going to university. Create a comfortable casual outfit for me.",
    );
    expect(field.controller!.text, isEmpty);
    await tester.ensureVisible(find.text('Generate with AI'));
    await tester.tap(find.text('Generate with AI'));
    await tester.pumpAndSettle();
    expect(stylist.calls, 0);
    expect(
      find.text('Describe your outfit to use AI Stylist.'),
      findsOneWidget,
    );
    expect(find.text('Share with AI Stylist?'), findsNothing);
  });

  test(
    'HTTP stylist sends only metadata and validates owned complete IDs',
    () async {
      Map<String, dynamic>? sent;
      final client = MockClient((request) async {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'outfits': [
              {
                'itemIds': ['top', 'bottom', 'shoes'],
                'explanation': 'Comfortable today.',
              },
            ],
          }),
          200,
        );
      });
      final service = HttpStylistService(
        endpoint: Uri.parse('https://worker.example/stylist'),
        demoToken: 'test-token',
        client: client,
      );
      final result = await service.recommend(
        prompt: '  casual today  ',
        wardrobe: wardrobe,
      );
      expect(result.single.items.map((item) => item.id), [
        'top',
        'bottom',
        'shoes',
      ]);
      expect(sent!['prompt'], 'casual today');
      expect(
        (sent!['items'] as List).first.keys,
        containsAll([
          'id',
          'category',
          'color',
          'season',
          'subcategory',
          'style',
        ]),
      );
      for (final forbidden in [
        'imageReference',
        'imageBase64',
        'size',
        'calendar',
      ]) {
        expect(jsonEncode(sent).contains(forbidden), isFalse);
      }
      client.close();
    },
  );

  test('HTTP stylist samples at most 100 metadata items from 188', () async {
    final largeWardrobe = <ClothingItem>[
      ...wardrobe,
      for (var index = 0; index < 185; index++)
        ClothingItem(
          id: 'extra-$index',
          name: 'Item $index',
          category: ClothingCategory
              .values[index % ClothingCategory.values.length],
          color: 'Blue',
          season: ClothingSeason.allSeasons,
        ),
    ];
    List<Map<String, dynamic>>? submitted;
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      submitted = (body['items'] as List)
          .cast<Map<String, dynamic>>();
      String pick(ClothingCategory category) => submitted!.firstWhere(
        (item) => item['category'] == category.name,
      )['id'] as String;
      return http.Response(
        jsonEncode({
          'outfits': [
            {
              'itemIds': [
                pick(ClothingCategory.tops),
                pick(ClothingCategory.bottoms),
                pick(ClothingCategory.shoes),
              ],
              'explanation': 'From the selected owned items.',
            },
          ],
        }),
        200,
      );
    });
    final service = HttpStylistService(
      endpoint: Uri.parse('https://worker.example/stylist'),
      demoToken: 'test-token',
      client: client,
    );
    final outfits = await service.recommend(
      prompt: 'University outfit',
      wardrobe: largeWardrobe,
    );
    expect(submitted, hasLength(100));
    expect(
      submitted!.map((item) => item['id']).toSet(),
      hasLength(100),
    );
    expect(
      submitted!.map((item) => item['category']).toSet(),
      containsAll(['tops', 'bottoms', 'shoes']),
    );
    expect(outfits.single.items, hasLength(3));
    expect(submitted!.toString(), isNot(contains('imageReference')));
    client.close();
  });

  test('HTTP stylist rejects invented and incomplete IDs', () async {
    for (final ids in [
      ['top', 'bottom', 'invented'],
      ['top', 'shoes'],
    ]) {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'outfits': [
              {'itemIds': ids, 'explanation': 'Nice'},
            ],
          }),
          200,
        ),
      );
      final service = HttpStylistService(
        endpoint: Uri.parse('https://worker.example/stylist'),
        demoToken: 'test-token',
        client: client,
      );
      await expectLater(
        service.recommend(prompt: 'Merhaba', wardrobe: wardrobe),
        throwsFormatException,
      );
      client.close();
    }
  });

  test('HTTP stylist rejects duplicate category combinations', () async {
    const extraShoe = ClothingItem(
      id: 'shoes-2',
      name: 'Other shoes',
      category: ClothingCategory.shoes,
      color: 'Black',
      season: ClothingSeason.allSeasons,
    );
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'outfits': [
            {
              'itemIds': ['top', 'bottom', 'shoes', 'shoes-2'],
              'explanation': 'Nice',
            },
          ],
        }),
        200,
      ),
    );
    final service = HttpStylistService(
      endpoint: Uri.parse('https://worker.example/stylist'),
      demoToken: 'test-token',
      client: client,
    );
    await expectLater(
      service.recommend(prompt: 'Merhaba', wardrobe: [...wardrobe, extraShoe]),
      throwsFormatException,
    );
    client.close();
  });

  test(
    'HTTP stylist distinguishes authentication, quota and Worker failures',
    () async {
      for (final (status, code, kind) in [
        (401, 'unauthorized', AiFailureKind.authentication),
        (503, 'upstream_quota_exceeded', AiFailureKind.quota),
        (502, 'upstream_response_invalid', AiFailureKind.invalidResponse),
        (503, 'service_not_configured', AiFailureKind.server),
      ]) {
        final client = MockClient(
          (_) async => http.Response('{"error":"$code"}', status),
        );
        final service = HttpStylistService(
          endpoint: Uri.parse('https://worker.example/stylist'),
          demoToken: 'test-token',
          client: client,
        );
        await expectLater(
          service.recommend(prompt: 'Casual', wardrobe: wardrobe),
          throwsA(
            isA<AiHttpException>().having((error) => error.kind, 'kind', kind),
          ),
        );
        client.close();
      }
    },
  );

  testWidgets('invalid AI category combination falls back to local outfits', (
    tester,
  ) async {
    const extraShoe = ClothingItem(
      id: 'shoes-2',
      name: 'Other shoes',
      category: ClothingCategory.shoes,
      color: 'Black',
      season: ClothingSeason.allSeasons,
    );
    final stylist = _Stylist()..outfitItems = [...wardrobe, extraShoe];
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(
          initialItems: [...wardrobe, extraShoe],
        ),
        weatherService: _Weather(),
        stylistService: stylist,
      ),
    );
    await tester.pumpAndSettle();
    await _openOutfits(tester);
    await tester.enterText(find.byType(TextField).last, 'Casual today');
    await tester.ensureVisible(find.text('Generate with AI'));
    await tester.tap(find.text('Generate with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(stylist.calls, 1);
    expect(find.textContaining('Showing rule-based outfits'), findsOneWidget);
    expect(find.text('RULE-BASED FALLBACK · YOUR OUTFIT'), findsWidgets);
    expect(find.text('Outfit 1'), findsOneWidget);
  });

  testWidgets('quota failure is explained while local outfits remain usable', (
    tester,
  ) async {
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(initialItems: wardrobe),
        weatherService: _Weather(),
        stylistService: _FailingStylist(
          const AiHttpException(
            AiFailureKind.quota,
            503,
            'upstream_quota_exceeded',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openOutfits(tester);
    await tester.enterText(find.byType(TextField).last, 'Casual today');
    await tester.ensureVisible(find.text('Generate with AI'));
    await tester.tap(find.text('Generate with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('AI Stylist is rate limited.'), findsOneWidget);
    expect(find.text('Outfit 1'), findsOneWidget);
  });

  testWidgets(
    'consent gates Turkish AI request; result uses existing outfit cards',
    (tester) async {
      final stylist = _Stylist();
      await tester.pumpWidget(
        WardrobeApp(
          wardrobeRepository: InMemoryWardrobeRepository(
            initialItems: wardrobe,
          ),
          weatherService: _Weather(),
          stylistService: stylist,
        ),
      );
      await tester.pumpAndSettle();
      await _openOutfits(tester);
      await tester.enterText(
        find.byType(TextField).last,
        'Bugün rahat bir kombin',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('Generate with AI'));
      await tester.tap(find.text('Generate with AI'));
      await tester.pumpAndSettle();
      expect(find.text('Share with AI Stylist?'), findsOneWidget);
      expect(stylist.calls, 0);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(stylist.calls, 1);
      expect(stylist.prompt, 'Bugün rahat bir kombin');
      expect(find.text('AI Stylist suggestions'), findsOneWidget);
      expect(find.text('AI STYLIST · YOUR OUTFIT'), findsOneWidget);
      expect(find.text('Rahat ve hava durumuna uygun.'), findsOneWidget);
      expect(find.text('I Wore This'), findsOneWidget);
      expect(find.byTooltip('Save Favorite'), findsOneWidget);
    },
  );

  testWidgets(
    'declined consent and invalid AI response use rule-based fallback',
    (tester) async {
      final stylist = _Stylist();
      await tester.pumpWidget(
        WardrobeApp(
          wardrobeRepository: InMemoryWardrobeRepository(
            initialItems: wardrobe,
          ),
          weatherService: _Weather(),
          stylistService: stylist,
        ),
      );
      await tester.pumpAndSettle();
      await _openOutfits(tester);
      await tester.enterText(find.byType(TextField).last, 'Business today');
      await tester.pump();
      await tester.ensureVisible(find.text('Generate with AI'));
      await tester.tap(find.text('Generate with AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use rule-based outfits'));
      await tester.pumpAndSettle();
      expect(stylist.calls, 0);
      expect(find.textContaining('AI upload was declined'), findsOneWidget);
      expect(find.text('RULE-BASED FALLBACK · YOUR OUTFIT'), findsWidgets);
      expect(find.text('Outfit 1'), findsOneWidget);
      stylist.fail = true;
      await tester.ensureVisible(find.text('Generate with AI'));
      await tester.tap(find.text('Generate with AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(stylist.calls, 1);
      expect(find.textContaining('Showing rule-based outfits'), findsOneWidget);
      expect(find.text('Outfit 1'), findsOneWidget);
    },
  );

  testWidgets('Outfits prompt requests consent and uses AI', (tester) async {
    final stylist = _Stylist();
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(initialItems: wardrobe),
        weatherService: _Weather(),
        stylistService: stylist,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Outfits'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Formal tonight');
    await tester.ensureVisible(find.text('Generate with AI'));
    await tester.tap(find.text('Generate with AI'));
    await tester.pumpAndSettle();
    expect(find.text('Share with AI Stylist?'), findsOneWidget);
    expect(stylist.calls, 0);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(stylist.calls, 1);
    expect(stylist.prompt, 'Formal tonight');
  });

  testWidgets(
    'Smart Generate ignores a filled AI prompt and never calls stylist',
    (tester) async {
      final stylist = _Stylist();
      await tester.pumpWidget(
        WardrobeApp(
          wardrobeRepository: InMemoryWardrobeRepository(
            initialItems: wardrobe,
          ),
          weatherService: _Weather(),
          stylistService: stylist,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Outfits'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Formal tonight');
      await tester.ensureVisible(find.text('Generate Outfits'));
      await tester.tap(find.text('Generate Outfits'));
      await tester.pumpAndSettle();
      expect(stylist.calls, 0);
      expect(find.text('Outfit 1'), findsOneWidget);
      expect(find.text('SMART GENERATE · YOUR OUTFIT'), findsWidgets);
      expect(find.byTooltip('Save Favorite'), findsOneWidget);
      expect(find.text('I Wore This'), findsOneWidget);
    },
  );

  testWidgets('new Smart result is not replaced by a late AI response', (
    tester,
  ) async {
    final stylist = _SlowStylist();
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(initialItems: wardrobe),
        weatherService: _Weather(),
        stylistService: stylist,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Outfits'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Formal tonight');
    await tester.ensureVisible(find.text('Generate with AI'));
    await tester.tap(find.text('Generate with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(stylist.calls, 1);
    await tester.ensureVisible(find.text('Generate with AI'));
    await tester.tap(find.text('Generate with AI'));
    await tester.pump();
    expect(stylist.calls, 1);
    await tester.ensureVisible(find.text('Generate Outfits'));
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    stylist.pending.complete([StylistOutfit(wardrobe, 'Late AI result')]);
    await tester.pumpAndSettle();
    expect(find.text('Late AI result'), findsNothing);
    expect(find.text('AI Stylist suggestions'), findsNothing);
    expect(find.text('Outfit 1'), findsOneWidget);
  });

  testWidgets('AI Stylist replaces Smart results in the shared cards', (
    tester,
  ) async {
    final stylist = _Stylist();
    await tester.pumpWidget(
      WardrobeApp(
        wardrobeRepository: InMemoryWardrobeRepository(initialItems: wardrobe),
        weatherService: _Weather(),
        stylistService: stylist,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Outfits'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate Outfits'));
    await tester.pumpAndSettle();
    expect(find.text('Outfit 1'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'A formal look');
    await tester.ensureVisible(find.text('Generate with AI'));
    await tester.tap(find.text('Generate with AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(stylist.calls, 1);
    expect(find.text('AI Stylist suggestions'), findsOneWidget);
    expect(find.text('Rahat ve hava durumuna uygun.'), findsOneWidget);
    expect(find.text('Outfit 1'), findsOneWidget);
    expect(find.byTooltip('Save Favorite'), findsOneWidget);
    expect(find.text('I Wore This'), findsOneWidget);
  });
}
