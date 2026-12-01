import 'package:flutter/material.dart';

import '../../features/home/presentation/screens/home_screen.dart';
import '../../features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';
import '../../features/wardrobe/data/http_clothing_analysis_service.dart';
import '../../features/wardrobe/data/sqlite_wardrobe_repository.dart';
import '../../features/wardrobe/domain/clothing_analysis_service.dart';
import '../../features/wardrobe/domain/wardrobe_repository.dart';
import '../../features/wardrobe/presentation/screens/wardrobe_screen.dart';

/// Owns top-level navigation; feature screens supply the tab content.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.wardrobeRepository,
    this.clothingAnalysisService,
  });

  final WardrobeRepository? wardrobeRepository;
  final ClothingAnalysisService? clothingAnalysisService;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _titles = ['Home', 'Wardrobe', 'Outfits', 'Profile'];
  int _selectedIndex = 0;
  late final WardrobeRepository _wardrobeRepository =
      widget.wardrobeRepository ?? SqliteWardrobeRepository();
  late final ClothingAnalysisService _clothingAnalysisService =
      widget.clothingAnalysisService ?? configuredClothingAnalysisService();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_titles[_selectedIndex])),
      body: SafeArea(
        child: IndexedStack(
          index: _selectedIndex,
          children: [
            const HomeScreen(),
            WardrobeScreen(
              repository: _wardrobeRepository,
              analysisService: _clothingAnalysisService,
            ),
            const OutfitsScreen(),
            const ProfileScreen(),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
        },
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.checkroom_outlined),
            selectedIcon: Icon(Icons.checkroom),
            label: 'Wardrobe',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'Outfits',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
