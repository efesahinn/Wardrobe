import 'package:flutter/material.dart';

import '../../features/calendar/data/device_calendar_service.dart';
import '../../features/calendar/domain/calendar_service.dart';
import '../../features/calendar/domain/calendar_state.dart';
import '../../features/home/presentation/screens/home_screen.dart';
import '../../features/outfit_recommendations/presentation/screens/outfits_screen.dart';
import '../../features/outfit_recommendations/domain/outfit_journal.dart';
import '../../features/outfit_recommendations/domain/outfit_engine.dart';
import '../../features/outfit_recommendations/domain/stylist_service.dart';
import '../../features/outfit_recommendations/domain/learned_compatibility.dart';
import '../../features/outfit_recommendations/data/asset_compatibility_loader.dart';
import '../../features/outfit_recommendations/data/http_stylist_service.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';
import '../../features/profile/data/file_profile_store.dart';
import '../../features/profile/domain/profile_preferences.dart';
import '../../features/wardrobe/data/http_clothing_analysis_service.dart';
import '../../features/wardrobe/data/sqlite_wardrobe_repository.dart';
import '../../features/wardrobe/data/demo_wardrobe_importer.dart';
import '../../features/wardrobe/domain/clothing_analysis_service.dart';
import '../../features/wardrobe/domain/clothing_item.dart';
import '../../features/wardrobe/domain/wardrobe_repository.dart';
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
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _titles = ['Home', 'Outfits', 'Wardrobe', 'Profile'];
  int _selectedIndex = 0;
  int _reuseRequest = 0;
  OutfitEntry? _reusedOutfit;
  late final StylistService _stylistService =
      widget.stylistService ?? configuredStylistService();
  late final WardrobeRepository _wardrobeRepository =
      widget.wardrobeRepository ?? SqliteWardrobeRepository();
  late final DemoWardrobeImporter _demoImporter = DemoWardrobeImporter(
    repository: _wardrobeRepository,
  );
  late final DemoWardrobeImporter _womenswearImporter = DemoWardrobeImporter(
    repository: _wardrobeRepository,
    collection: DemoWardrobeCollection.womenswear,
  );
  late final ClothingAnalysisService _clothingAnalysisService =
      widget.clothingAnalysisService ?? configuredClothingAnalysisService();
  late final WeatherService _weatherService =
      widget.weatherService ?? OpenMeteoWeatherService();
  late final WeatherState _weatherState = WeatherState(_weatherService);
  late final CalendarState _calendarState = CalendarState(
    widget.calendarService ?? const DeviceCalendarService(),
  );
  late final ProfileStore _profileStore =
      widget.profileStore ?? FileProfileStore();
  late final Future<LearnedCompatibility?>? _compatibility =
      learnedCompatibilityEnabled ? loadLearnedCompatibility() : null;
  Future<List<ClothingItem>>? _wardrobeItems;
  int _journalVersion = 0;
  Set<OutfitOccasion> _profileStyles = const {};

  @override
  void dispose() {
    _weatherState.dispose();
    _calendarState.dispose();
    super.dispose();
  }

  void _selectTab(int index) => setState(() => _selectedIndex = index);

  void _reuseOutfit(OutfitEntry entry) => setState(() {
    _selectedIndex = 1;
    _reusedOutfit = entry;
    _reuseRequest++;
  });

  void _refreshWardrobe() {
    setState(() => _wardrobeItems = null);
  }

  @override
  Widget build(BuildContext context) {
    final items = _wardrobeItems ??= Future.sync(_wardrobeRepository.getAll);
    return Scaffold(
      appBar: _selectedIndex == 0 || _selectedIndex == 1
          ? null
          : AppBar(title: Text(_titles[_selectedIndex])),
      body: SafeArea(
        child: IndexedStack(
          index: _selectedIndex,
          children: [
            HomeScreen(
              weatherState: _weatherState,
              calendarState: _calendarState,
            ),
            OutfitsScreen(
              items: items,
              weatherState: _weatherState,
              calendarState: _calendarState,
              preferredStyles: _profileStyles,
              journalVersion: _journalVersion,
              stylistService: _stylistService,
              reusedOutfit: _reusedOutfit,
              reuseRequest: _reuseRequest,
              journal: widget.outfitJournal,
              onJournalChanged: () => setState(() => _journalVersion++),
              compatibility: _compatibility,
            ),
            WardrobeScreen(
              repository: _wardrobeRepository,
              items: items,
              onRefresh: _refreshWardrobe,
              analysisService: _clothingAnalysisService,
              onPhotoRecovered: () {
                if (_selectedIndex == 0 &&
                    ModalRoute.of(context)?.isCurrent == true) {
                  _selectTab(2);
                }
              },
            ),
            ProfileScreen(
              store: _profileStore,
              items: items,
              demoImporter: _demoImporter,
              womenswearImporter: _womenswearImporter,
              onWardrobeChanged: _refreshWardrobe,
              journal: widget.outfitJournal,
              journalVersion: _journalVersion,
              onReuseOutfit: _reuseOutfit,
              onJournalChanged: () => setState(() => _journalVersion++),
              onPreferencesChanged: (preferences) => setState(() {
                _profileStyles = preferences.styles;
              }),
            ),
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
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'Outfits',
          ),
          NavigationDestination(
            icon: Icon(Icons.checkroom_outlined),
            selectedIcon: Icon(Icons.checkroom),
            label: 'Wardrobe',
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
