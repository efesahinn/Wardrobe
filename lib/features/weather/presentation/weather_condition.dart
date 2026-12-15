import 'package:flutter/material.dart';

/// Open-Meteo WMO weather codes grouped for compact display.
({String label, IconData icon}) weatherCondition(int code) => switch (code) {
  0 => (label: 'Clear sky', icon: Icons.wb_sunny_outlined),
  1 => (label: 'Mainly clear', icon: Icons.wb_sunny_outlined),
  2 => (label: 'Partly cloudy', icon: Icons.wb_cloudy_outlined),
  3 => (label: 'Overcast', icon: Icons.cloud_outlined),
  45 || 48 => (label: 'Fog', icon: Icons.foggy),
  >= 51 && <= 57 => (label: 'Drizzle', icon: Icons.grain),
  >= 61 && <= 67 => (label: 'Rain', icon: Icons.water_drop_outlined),
  >= 71 && <= 77 => (label: 'Snow', icon: Icons.ac_unit),
  >= 80 && <= 82 => (label: 'Rain showers', icon: Icons.water_drop_outlined),
  85 || 86 => (label: 'Snow showers', icon: Icons.ac_unit),
  >= 95 && <= 99 => (label: 'Thunderstorm', icon: Icons.thunderstorm_outlined),
  _ => (label: 'Current conditions', icon: Icons.cloud_outlined),
};
