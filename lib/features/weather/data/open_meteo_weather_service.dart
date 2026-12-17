import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/weather.dart';

class OpenMeteoWeatherService implements WeatherService {
  OpenMeteoWeatherService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  Future<Map<String, dynamic>> _get(Uri uri) async {
    final response = await _client
        .get(uri)
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw StateError('Weather service unavailable (${response.statusCode}).');
    }
    final data = jsonDecode(response.body);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid weather response.');
    }
    return data;
  }

  @override
  Future<CurrentWeather> fetchCurrent(WeatherCity city) async {
    final data = await _get(
      Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': '${city.latitude}',
        'longitude': '${city.longitude}',
        'current':
            'temperature_2m,apparent_temperature,precipitation,weather_code',
        'timezone': 'auto',
      }),
    );
    final current = data['current'];
    if (current is! Map<String, dynamic>) {
      throw const FormatException('Missing current weather.');
    }
    final temperature = current['temperature_2m'];
    final apparent = current['apparent_temperature'];
    final precipitation = current['precipitation'];
    final code = current['weather_code'];
    if (temperature is! num ||
        apparent is! num ||
        precipitation is! num ||
        code is! int) {
      throw const FormatException('Invalid current weather values.');
    }
    return CurrentWeather(
      city: city,
      temperatureC: temperature.toDouble(),
      apparentTemperatureC: apparent.toDouble(),
      precipitationMm: precipitation.toDouble(),
      weatherCode: code,
    );
  }

  @override
  Future<List<WeatherCity>> searchCities(String query) async {
    if (query.trim().length < 2) return [];
    final data = await _get(
      Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
        'name': query.trim(),
        'count': '5',
        'language': 'en',
        'format': 'json',
      }),
    );
    final results = data['results'];
    if (results == null) return [];
    if (results is! List) throw const FormatException('Invalid city results.');
    return results.map((result) {
      if (result is! Map<String, dynamic> ||
          result['name'] is! String ||
          result['country'] is! String ||
          result['latitude'] is! num ||
          result['longitude'] is! num) {
        throw const FormatException('Invalid city result.');
      }
      return WeatherCity(
        result['name'] as String,
        result['country'] as String,
        (result['latitude'] as num).toDouble(),
        (result['longitude'] as num).toDouble(),
      );
    }).toList();
  }
}
