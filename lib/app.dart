import 'package:flutter/material.dart';

import 'features/calendar/domain/calendar_service.dart';
import 'core/constants/app_constants.dart';
import 'core/routing/app_routes.dart';
import 'core/theme/app_theme.dart';
import 'features/wardrobe/domain/clothing_analysis_service.dart';
import 'features/wardrobe/domain/wardrobe_repository.dart';
import 'features/profile/domain/profile_preferences.dart';
import 'features/outfit_recommendations/domain/outfit_journal.dart';
import 'features/outfit_recommendations/domain/stylist_service.dart';
import 'features/weather/domain/weather.dart';

class WardrobeApp extends StatelessWidget {
  const WardrobeApp({
    super.key,
    this.wardrobeRepository,
    this.clothingAnalysisService,
    this.weatherService,
    this.calendarService,
    this.profileStore,
    this.outfitJournal,
    this.stylistService,
  });

  final WardrobeRepository? wardrobeRepository;
  final ClothingAnalysisService? clothingAnalysisService;
  final WeatherService? weatherService;
  final CalendarService? calendarService;
  final ProfileStore? profileStore;
  final OutfitJournal? outfitJournal;
  final StylistService? stylistService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: appTheme,
      initialRoute: homeRoute,
      routes: buildAppRoutes(
        wardrobeRepository: wardrobeRepository,
        clothingAnalysisService: clothingAnalysisService,
        weatherService: weatherService,
        calendarService: calendarService,
        profileStore: profileStore,
        outfitJournal: outfitJournal,
        stylistService: stylistService,
      ),
    );
  }
}
