import 'package:flutter/material.dart';

import '../../features/calendar/data/device_calendar_service.dart';
import '../../features/calendar/domain/calendar_service.dart';
import '../../features/calendar/domain/calendar_state.dart';
import '../../features/home/presentation/screens/home_screen.dart';
import '../../features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';
import '../../features/wardrobe/data/http_clothing_analysis_service.dart';
import '../../features/wardrobe/data/sqlite_wardrobe_repository.dart';
import '../../features/wardrobe/domain/clothing_analysis_service.dart';
import '../../features/wardrobe/domain/clothing_item.dart';
import '../../features/wardrobe/domain/wardrobe_repository.dart';
import '../../features/wardrobe/presentation/screens/clothing_detail_screen.dart';
import '../../features/wardrobe/presentation/screens/clothing_form_screen.dart';
import '../../features/wardrobe/presentation/screens/wardrobe_screen.dart';
import '../../features/weather/data/open_meteo_weather_service.dart';
import '../../features/weather/domain/weather.dart';
import '../../features/weather/domain/weather_state.dart';

/// Owns top-level navigation; feature screens supply the tab content.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.wardrobeRepository,
    this.clothingAnalysisService,
    this.weatherService,
    this.calendarService,
  });

  final WardrobeRepository? wardrobeRepository;
  final ClothingAnalysisService? clothingAnalysisService;
  final WeatherService? weatherService;
  final CalendarService? calendarService;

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
  late final WeatherService _weatherService =
      widget.weatherService ?? OpenMeteoWeatherService();
  late final WeatherState _weatherState = WeatherState(_weatherService);
  late final CalendarState _calendarState = CalendarState(
    widget.calendarService ?? const DeviceCalendarService(),
  );
  Future<List<ClothingItem>>? _wardrobeItems;

  @override
  void dispose() {
    _weatherState.dispose();
    _calendarState.dispose();
    super.dispose();
  }

  void _selectTab(int index) => setState(() => _selectedIndex = index);

  void _refreshWardrobe() {
    setState(() => _wardrobeItems = null);
  }

  Future<void> _openHomeClothing([ClothingItem? item]) async {
    final saved = await Navigator.of(context).push(
      MaterialPageRoute<ClothingItem>(
        builder: (_) => item == null
            ? ClothingFormScreen(
                repository: _wardrobeRepository,
                analysisService: _clothingAnalysisService,
              )
            : ClothingDetailScreen(
                item: item,
                repository: _wardrobeRepository,
                analysisService: _clothingAnalysisService,
              ),
      ),
    );
    if (mounted && (item != null || saved != null)) _refreshWardrobe();
  }

  @override
  Widget build(BuildContext context) {
    final items = _wardrobeItems ??= Future.sync(_wardrobeRepository.getAll);
    return Scaffold(
      appBar: AppBar(title: Text(_titles[_selectedIndex])),
      body: SafeArea(
        child: IndexedStack(
          index: _selectedIndex,
          children: [
            HomeScreen(
              items: items,
              onAddClothing: _openHomeClothing,
              onViewAll: () => _selectTab(1),
              onOpenClothing: _openHomeClothing,
              onRetry: _refreshWardrobe,
              weatherState: _weatherState,
              calendarState: _calendarState,
            ),
            WardrobeScreen(
              repository: _wardrobeRepository,
              items: items,
              onRefresh: _refreshWardrobe,
              analysisService: _clothingAnalysisService,
              onPhotoRecovered: () {
                if (_selectedIndex == 0 &&
                    ModalRoute.of(context)?.isCurrent == true) {
                  _selectTab(1);
                }
              },
            ),
            OutfitsScreen(items: items, weatherState: _weatherState),
            const ProfileScreen(),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: _selectTab,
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
