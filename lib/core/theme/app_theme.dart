import 'package:flutter/material.dart';

const appPrimary = Color(0xFF235C49);
const appSage = Color(0xFFDCECE0);
const appBackground = Color(0xFFF7F8F4);
const weatherCardColor = Color(0xFFE8F0F7);
const calendarCardColor = Color(0xFFF1EDF7);

final ThemeData appTheme = ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(seedColor: appPrimary).copyWith(
    primary: appPrimary,
    primaryContainer: appSage,
    surface: appBackground,
  ),
  scaffoldBackgroundColor: appBackground,
  cardTheme: CardThemeData(
    elevation: 0,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
  ),
  appBarTheme: const AppBarTheme(
    centerTitle: false,
    backgroundColor: appBackground,
    foregroundColor: appPrimary,
  ),
  inputDecorationTheme: const InputDecorationTheme(
    border: OutlineInputBorder(),
  ),
);
