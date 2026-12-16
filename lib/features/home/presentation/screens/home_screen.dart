import 'package:flutter/material.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../calendar/domain/calendar_state.dart';
import '../../../calendar/presentation/widgets/today_schedule_card.dart';
import '../../../weather/domain/weather_state.dart';
import '../../../weather/presentation/widgets/weather_card.dart';
import '../widgets/community_inspiration.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.weatherState,
    required this.calendarState,
  });

  final WeatherState weatherState;
  final CalendarState calendarState;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      key: const PageStorageKey('home-scroll'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 4),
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
                          color: appInk,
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
                        color: appMuted,
                      ),
                    ),
                  ],
                ),
              ),
              WeatherCard(state: weatherState),
              TodayScheduleCard(state: calendarState),
              const CommunityInspiration(),
            ],
          ),
        ),
      ),
    );
  }
}
