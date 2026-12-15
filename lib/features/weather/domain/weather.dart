class WeatherCity {
  const WeatherCity(this.name, this.country, this.latitude, this.longitude);

  final String name;
  final String country;
  final double latitude;
  final double longitude;

  static const izmir = WeatherCity('Izmir', 'Türkiye', 38.4237, 27.1428);
}

class CurrentWeather {
  const CurrentWeather({
    required this.city,
    required this.temperatureC,
    required this.apparentTemperatureC,
    required this.precipitationMm,
    required this.weatherCode,
  });

  final WeatherCity city;
  final double temperatureC;
  final double apparentTemperatureC;
  final double precipitationMm;
  final int weatherCode;
}

/// Shared weather contract for Home and future outfit recommendations.
abstract class WeatherService {
  Future<CurrentWeather> fetchCurrent(WeatherCity city);
  Future<List<WeatherCity>> searchCities(String query);
}
