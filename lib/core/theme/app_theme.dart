import 'package:flutter/material.dart';

const appBackground = Color(0xFFFAF9F6);
const appCard = Color(0xFFFFFFFF);
const appInk = Color(0xFF1C1C1C);
const appAction = Color(0xFF222222);
const appMuted = Color(0xFF77736E);
const appSelected = Color(0xFFEEEAE3);
const appBorder = Color(0xFFE7E5E1);
const weatherCardColor = appCard;
const calendarCardColor = appCard;

final ThemeData appTheme = ThemeData(
  useMaterial3: true,
  colorScheme: const ColorScheme.light(
    primary: appAction,
    onPrimary: appCard,
    primaryContainer: appSelected,
    onPrimaryContainer: appInk,
    secondary: appMuted,
    onSecondary: appCard,
    surface: appBackground,
    onSurface: appInk,
    surfaceContainerLow: appCard,
    surfaceContainer: appSelected,
    onSurfaceVariant: appMuted,
    outline: appBorder,
    outlineVariant: appBorder,
  ),
  scaffoldBackgroundColor: appBackground,
  cardTheme: CardThemeData(
    color: appCard,
    elevation: 0,
    margin: const EdgeInsets.symmetric(vertical: 4),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: appBorder),
    ),
  ),
  appBarTheme: const AppBarTheme(
    centerTitle: false,
    backgroundColor: appBackground,
    foregroundColor: appInk,
    elevation: 0,
  ),
  dialogTheme: DialogThemeData(
    backgroundColor: appCard,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  ),
  bottomSheetTheme: const BottomSheetThemeData(backgroundColor: appCard),
  navigationBarTheme: const NavigationBarThemeData(
    backgroundColor: appCard,
    indicatorColor: appSelected,
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      backgroundColor: appAction,
      foregroundColor: appCard,
      minimumSize: const Size(0, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      foregroundColor: appInk,
      minimumSize: const Size(0, 48),
      side: const BorderSide(color: appBorder),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(foregroundColor: appInk),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: appCard,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: appBorder),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: appBorder),
    ),
  ),
  chipTheme: ChipThemeData(
    backgroundColor: appCard,
    selectedColor: appSelected,
    side: const BorderSide(color: appBorder),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  ),
  dividerTheme: const DividerThemeData(color: appBorder),
);
