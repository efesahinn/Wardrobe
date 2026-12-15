import 'package:flutter/material.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../calendar/domain/calendar_state.dart';
import '../../../calendar/presentation/widgets/today_schedule_card.dart';
import '../../../weather/domain/weather_state.dart';
import '../../../weather/presentation/widgets/weather_card.dart';
import '../../../outfit_recommendations/presentation/widgets/outfit_prompt_field.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.weatherState,
    required this.calendarState,
    required this.onGenerateOutfit,
    required this.onStyleMe,
    required this.stylistAvailable,
  });

  final WeatherState weatherState;
  final CalendarState calendarState;
  final VoidCallback onGenerateOutfit;
  final void Function(String prompt, bool consent) onStyleMe;
  final bool stylistAvailable;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _prompt = '';

  Future<void> _generate() async {
    final prompt = _prompt.trim();
    if (prompt.isEmpty) {
      widget.onGenerateOutfit();
      return;
    }
    final consent =
        widget.stylistAvailable && await requestStylistConsent(context);
    if (mounted) widget.onStyleMe(prompt, consent);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      key: const PageStorageKey('home-scroll'),
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 18,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        appName,
                        style: theme.textTheme.headlineLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: appPrimary,
                        ),
                      ),
                    ),
                    Text(
                      'Your day, your style.',
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      MaterialLocalizations.of(context)
                          .formatFullDate(DateTime.now()),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              WeatherCard(state: widget.weatherState),
              TodayScheduleCard(state: widget.calendarState),
              Card.filled(
                margin: EdgeInsets.zero,
                color: appSage,
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 14,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.auto_awesome_outlined,
                            color: appPrimary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'What to wear today?',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Text('Find an outfit from the clothes you own.'),
                      OutfitPromptField(onChanged: (value) => _prompt = value),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _generate,
                          child: const Text(
                            'Generate Outfit',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
