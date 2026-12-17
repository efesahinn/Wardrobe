import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wardrobe_plus/features/weather/data/open_meteo_weather_service.dart';
import 'package:wardrobe_plus/features/weather/domain/weather.dart';
import 'package:wardrobe_plus/features/weather/domain/weather_state.dart';
import 'package:wardrobe_plus/features/weather/presentation/widgets/weather_card.dart';

class _FakeWeatherService implements WeatherService {
  int calls = 0;
  bool fail = false;
  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async {
    calls++;
    if (fail) throw StateError('offline');
    return CurrentWeather(
      city: city,
      temperatureC: 24,
      apparentTemperatureC: 25,
      precipitationMm: 0.3,
      weatherCode: 3,
    );
  }

  @override
  Future<List<WeatherCity>> searchCities(String query) async => [
    const WeatherCity('Ankara', 'Türkiye', 39.93, 32.86),
  ];
}

void main() {
  test(
    'Open-Meteo requests and parses current weather and geocoding',
    () async {
      final urls = <Uri>[];
      final service = OpenMeteoWeatherService(
        client: MockClient((request) async {
          urls.add(request.url);
          if (request.url.host.startsWith('geocoding')) {
            return http.Response(
              '{"results":[{"name":"Ankara","country":"Türkiye","latitude":39.93,"longitude":32.86}]}',
              200,
            );
          }
          return http.Response(
            '{"current":{"temperature_2m":24.5,"apparent_temperature":25.2,"precipitation":0.3,"weather_code":3}}',
            200,
          );
        }),
      );
      final weather = await service.fetchCurrent(WeatherCity.izmir);
      expect(weather.temperatureC, 24.5);
      expect(weather.apparentTemperatureC, 25.2);
      expect(weather.precipitationMm, 0.3);
      expect(weather.weatherCode, 3);
      expect(
        urls.first.queryParameters['current'],
        'temperature_2m,apparent_temperature,precipitation,weather_code',
      );
      final cities = await service.searchCities('Ankara');
      expect(cities.single.name, 'Ankara');
      expect(urls.last.queryParameters['name'], 'Ankara');
    },
  );

  test('rejects incomplete weather responses', () async {
    final service = OpenMeteoWeatherService(
      client: MockClient((_) async => http.Response('{"current":{}}', 200)),
    );
    await expectLater(
      service.fetchCurrent(WeatherCity.izmir),
      throwsFormatException,
    );
  });

  testWidgets('card supports error, refresh, and manual city selection', (
    tester,
  ) async {
    final service = _FakeWeatherService()..fail = true;
    final state = WeatherState(service);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: WeatherCard(state: state)),
      ),
    );
    await tester.pump();
    expect(find.text('Weather unavailable. Please try again.'), findsOneWidget);
    service.fail = false;
    await tester.tap(find.byTooltip('Refresh weather'));
    await tester.pump();
    expect(find.textContaining('24.0°C'), findsOneWidget);
    expect(find.textContaining('Overcast'), findsOneWidget);
    expect(find.textContaining('Weather code'), findsNothing);
    expect(find.text('Weather data by Open-Meteo'), findsOneWidget);
    await tester.tap(find.byTooltip('Choose city'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Ankara');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ankara').last);
    await tester.pumpAndSettle();
    expect(find.text('Weather · Ankara'), findsOneWidget);
    expect(service.calls, 3);
  });
}
