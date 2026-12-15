import 'package:flutter/foundation.dart';

import 'weather.dart';

/// One selected city and current reading shared by Home and Outfits.
class WeatherState extends ChangeNotifier {
  WeatherState(this.service) {
    refresh();
  }

  final WeatherService service;
  WeatherCity city = WeatherCity.izmir;
  CurrentWeather? current;
  bool loading = false;
  bool error = false;
  int _requestId = 0;
  bool _disposed = false;

  Future<void> selectCity(WeatherCity value) async {
    city = value;
    current = null;
    await refresh();
  }

  Future<void> refresh() async {
    final requestId = ++_requestId;
    loading = true;
    error = false;
    notifyListeners();
    try {
      final result = await service.fetchCurrent(city);
      if (_disposed || requestId != _requestId) return;
      current = result;
    } catch (_) {
      if (_disposed || requestId != _requestId) return;
      current = null;
      error = true;
    }
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
