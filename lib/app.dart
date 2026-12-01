import 'package:flutter/material.dart';

import 'core/constants/app_constants.dart';
import 'core/routing/app_routes.dart';
import 'core/theme/app_theme.dart';
import 'features/wardrobe/domain/clothing_analysis_service.dart';
import 'features/wardrobe/domain/wardrobe_repository.dart';

class WardrobeApp extends StatelessWidget {
  const WardrobeApp({
    super.key,
    this.wardrobeRepository,
    this.clothingAnalysisService,
  });

  final WardrobeRepository? wardrobeRepository;
  final ClothingAnalysisService? clothingAnalysisService;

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
      ),
    );
  }
}
