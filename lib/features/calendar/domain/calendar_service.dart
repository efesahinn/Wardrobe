enum CalendarStatus { disconnected, ready, empty, denied, unsupported, error }

class CalendarEvent {
  const CalendarEvent({
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
  });

  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
}

class CalendarResult {
  const CalendarResult(this.status, this.events);
  final CalendarStatus status;
  final List<CalendarEvent> events;
}

/// Local calendar boundary for Home and future outfit context.
abstract class CalendarService {
  /// May request permission; call only after an explicit user action.
  Future<CalendarResult> connect();

  /// Reads only when access is already granted; never prompts for permission.
  Future<CalendarResult> readToday();
}
