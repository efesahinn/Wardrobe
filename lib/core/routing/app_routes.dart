import 'package:flutter/material.dart';

import '../../features/favorites/presentation/screens/favorites_screen.dart';
import '../../features/profile/domain/profile_preferences.dart';
import '../../features/calendar/domain/calendar_service.dart';
import '../../features/wardrobe/domain/clothing_analysis_service.dart';
import '../../features/wardrobe/domain/wardrobe_repository.dart';
import '../../features/wear_history/presentation/screens/wear_history_screen.dart';
import '../../features/weather/domain/weather.dart';
import 'app_shell.dart';
import 'route_paths.dart';

export 'route_paths.dart';

Map<String, WidgetBuilder> buildAppRoutes({
  WardrobeRepository? wardrobeRepository,
  ClothingAnalysisService? clothingAnalysisService,
  WeatherService? weatherService,
  CalendarService? calendarService,
  ProfileStore? profileStore,
}) => {
  homeRoute: (context) => AppShell(
    wardrobeRepository: wardrobeRepository,
    clothingAnalysisService: clothingAnalysisService,
    weatherService: weatherService,
    calendarService: calendarService,
    profileStore: profileStore,
  ),
  favoritesRoute: (context) => const FavoritesScreen(),
  wearHistoryRoute: (context) => const WearHistoryScreen(),
};
