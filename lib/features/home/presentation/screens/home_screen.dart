import 'package:flutter/material.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../calendar/domain/calendar_state.dart';
import '../../../calendar/presentation/widgets/today_schedule_card.dart';
import '../../../weather/domain/weather_state.dart';
import '../../../weather/presentation/widgets/weather_card.dart';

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

  Future<void> _styleMe() async {
    final prompt = _prompt.trim();
    if (prompt.isEmpty) return;
    var consent = false;
    if (widget.stylistAvailable) {
      consent =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Share with AI Stylist?'),
              content: const Text(
                'Your request, clothing item IDs and metadata, and current weather will be sent to the AI service. Clothing photos and calendar events are never sent.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Use rule-based outfits'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Continue'),
                ),
              ],
            ),
          ) ??
          false;
    }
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
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: widget.onGenerateOutfit,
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
              Card.outlined(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      Text(
                        'AI Stylist',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextField(
                        minLines: 2,
                        maxLines: 4,
                        maxLength: 600,
                        decoration: const InputDecoration(
                          hintText: 'Tell us your mood, plans and style...',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (value) => setState(() => _prompt = value),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _prompt.trim().isEmpty ? null : _styleMe,
                          child: const Text('Style Me'),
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
