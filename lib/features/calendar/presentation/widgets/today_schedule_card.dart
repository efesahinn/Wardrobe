import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/calendar_service.dart';
import '../../domain/calendar_state.dart';

class TodayScheduleCard extends StatelessWidget {
  const TodayScheduleCard({super.key, required this.state});

  final CalendarState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => Card.outlined(
      margin: EdgeInsets.zero,
      color: calendarCardColor,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Row(
              children: [
                const Icon(Icons.calendar_today_outlined, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    "Today's Schedule",
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            if (state.loading)
              const LinearProgressIndicator(semanticsLabel: 'Loading schedule'),
            if (!state.loading) ...[
              Text(switch (state.status) {
                CalendarStatus.disconnected =>
                  'Connect your calendar to see today’s events.',
                CalendarStatus.empty => 'No events today.',
                CalendarStatus.denied => 'Calendar access was denied.',
                CalendarStatus.unsupported =>
                  'Calendar is unavailable on this platform.',
                CalendarStatus.error => 'Could not load today’s events.',
                CalendarStatus.ready => 'Events on your device today:',
              }),
              if (state.status == CalendarStatus.ready)
                for (final event in state.events)
                  Text(
                    event.allDay
                        ? '${event.title} · All day'
                        : '${event.title} · ${TimeOfDay.fromDateTime(event.start).format(context)}–${TimeOfDay.fromDateTime(event.end).format(context)}',
                  ),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!state.connected &&
                    state.status != CalendarStatus.unsupported)
                  OutlinedButton(
                    onPressed: state.loading ? null : state.connect,
                    child: const Text('Connect calendar'),
                  ),
                if (state.connected)
                  OutlinedButton(
                    onPressed: state.loading ? null : state.refresh,
                    child: const Text('Refresh schedule'),
                  ),
                if (state.status != CalendarStatus.disconnected &&
                    state.status != CalendarStatus.unsupported)
                  TextButton(
                    onPressed: state.loading ? null : state.disconnect,
                    child: const Text('Disconnect calendar'),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
