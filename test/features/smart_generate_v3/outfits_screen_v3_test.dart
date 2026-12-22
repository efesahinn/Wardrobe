import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/embedding_cache.dart';
import 'package:wardrobe_plus/features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/onnx_visual_runtime.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/data/v3_settings_store.dart';
import 'package:wardrobe_plus/features/smart_generate_v3/smart_generate_v3.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';
import 'package:wardrobe_plus/features/weather/domain/weather_state.dart';

import 'v3_test_support.dart';

class _Weather implements WeatherService {
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async => CurrentWeather(
    city: city,
    temperatureC: 9,
    apparentTemperatureC: 7,
    precipitationMm: 0,
    weatherCode: 3,
  );

  @override
  Future<List<WeatherCity>> searchCities(String query) async => const [];
}

/// In-memory switch so the widget test needs no file system.
class _MemorySettings extends SmartGenerateV3SettingsStore {
  _MemorySettings([this.value = false]);
  bool value;
  int saves = 0;

  @override
  Future<bool> loadEnabled() async => value;

  @override
  Future<void> saveEnabled(bool enabled) async {
    value = enabled;
    saves++;
  }
}

/// These tests never reach the embedding step (v3 off, or no model), so the
/// cache is never opened; it is injected so no platform database is needed.
EmbeddingCache _unusedCache() =>
    EmbeddingCache(databaseFactory: databaseFactoryFfi, path: inMemoryDatabasePath);

List<String> _garmentTexts(WidgetTester tester, List<ClothingItem> wardrobe) {
  final names = wardrobe.map((item) => item.name).toSet();
  return [
    for (final text in tester.widgetList<Text>(find.byType(Text)))
      if (names.any((name) => (text.data ?? '').contains(name)))
        text.data!,
  ];
}

Future<List<String>> _generate(
  WidgetTester tester, {
  SmartGenerateV3? v3,
  required List<ClothingItem> wardrobe,
}) async {
  // A tall surface builds the whole screen, notices and all outfits.
  tester.view.physicalSize = const Size(1200, 5000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final weather = WeatherState(_Weather());
  addTearDown(weather.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: OutfitsScreen(
          key: UniqueKey(),
          items: Future.value(wardrobe),
          weatherState: weather,
          smartGenerateV3: v3,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Generate Outfits'));
  await tester.tap(find.text('Generate Outfits'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Outfit 1'));
  await tester.pumpAndSettle();
  return _garmentTexts(tester, wardrobe);
}

void main() {
  setUpAll(sqfliteFfiInit);
  final wardrobe = sampleWardrobe();

  testWidgets('without v3 the screen has no experimental switch', (
    tester,
  ) async {
    await _generate(tester, wardrobe: wardrobe);
    expect(find.text('Experimental: visual ranking (v3)'), findsNothing);
  });

  testWidgets('v3 present but off: switch is off and results equal v2', (
    tester,
  ) async {
    final v2 = await _generate(tester, wardrobe: wardrobe);
    expect(v2, isNotEmpty);

    var opened = 0;
    final v3 = SmartGenerateV3(
      cache: _unusedCache(),
      settings: _MemorySettings(),
      manifestLoader: () async => committedManifest(),
      runtimeOpener: (_) async {
        opened++;
        return FakeVisualRuntime();
      },
    );
    final withV3 = await _generate(tester, v3: v3, wardrobe: wardrobe);

    final toggle = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(toggle.value, isFalse);
    expect(withV3, v2);
    expect(opened, 0, reason: 'the model is not loaded while v3 is off');
    expect(find.textContaining('Visual ranking unavailable'), findsNothing);
  });

  testWidgets('turning the switch on is saved', (tester) async {
    final settings = _MemorySettings();
    final v3 = SmartGenerateV3(
      cache: _unusedCache(),
      settings: settings,
      manifestLoader: () async => committedManifest(),
      runtimeOpener: (_) async =>
          throw const ModelIntegrityException('missing asset'),
    );
    await _generate(tester, v3: v3, wardrobe: wardrobe);
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(settings.value, isTrue);
    expect(settings.saves, 1);
  });

  testWidgets('v3 on without model files shows v2 and says why', (
    tester,
  ) async {
    final v2 = await _generate(tester, wardrobe: wardrobe);
    final v3 = SmartGenerateV3(
      cache: _unusedCache(),
      settings: _MemorySettings(true),
      manifestLoader: () async => committedManifest(),
      runtimeOpener: (_) async =>
          throw const ModelIntegrityException('missing asset'),
    );
    final withV3 = await _generate(tester, v3: v3, wardrobe: wardrobe);
    expect(withV3, v2);
    expect(
      find.textContaining('Visual ranking unavailable'),
      findsOneWidget,
    );
  });
}
