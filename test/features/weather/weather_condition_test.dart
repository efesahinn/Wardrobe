import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/weather/presentation/weather_condition.dart';

void main() {
  test('WMO codes have readable labels and suitable icons', () {
    expect(weatherCondition(0).label, 'Clear sky');
    expect(weatherCondition(0).icon, Icons.wb_sunny_outlined);
    expect(weatherCondition(3).label, 'Overcast');
    expect(weatherCondition(61).label, 'Rain');
    expect(weatherCondition(71).icon, Icons.ac_unit);
    expect(weatherCondition(95).label, 'Thunderstorm');
    expect(weatherCondition(999).label, 'Current conditions');
  });
}
