import 'package:flutter/material.dart';

import '../../features/favorites/presentation/screens/favorites_screen.dart';
import '../../features/outfit_recommendations/data/in_memory_outfit_journal.dart';
import '../../features/outfit_recommendations/data/sqlite_outfit_journal.dart';
import '../../features/outfit_recommendations/domain/outfit_journal.dart';
import '../../features/outfit_recommendations/domain/stylist_service.dart';
import '../../features/profile/domain/profile_preferences.dart';
import '../../features/calendar/domain/calendar_service.dart';
import '../../features/wardrobe/domain/clothing_analysis_service.dart';
import '../../features/wardrobe/domain/wardrobe_repository.dart';
import '../../features/wardrobe/data/sqlite_wardrobe_repository.dart';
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
  OutfitJournal? outfitJournal,
  StylistService? stylistService,
  bool enableSmartGenerateV3 = false,
}) {
  final wardrobe = wardrobeRepository ?? SqliteWardrobeRepository();
  final journal =
      outfitJournal ??
      (wardrobe is SqliteWardrobeRepository
          ? SqliteOutfitJournal(
              databaseFactory: wardrobe.databaseFactory,
              databasePath: wardrobe.databasePath,
            )
          : InMemoryOutfitJournal());
  return {
    homeRoute: (context) => AppShell(
      wardrobeRepository: wardrobe,
      clothingAnalysisService: clothingAnalysisService,
      weatherService: weatherService,
      calendarService: calendarService,
      profileStore: profileStore,
      outfitJournal: journal,
      stylistService: stylistService,
      enableSmartGenerateV3: enableSmartGenerateV3,
    ),
    favoritesRoute: (context) =>
        FavoritesScreen(journal: journal, wardrobe: wardrobe),
    wearHistoryRoute: (context) =>
        WearHistoryScreen(journal: journal, wardrobe: wardrobe),
  };
}
