import '../../calendar/domain/calendar_service.dart';
import 'outfit_engine.dart';

class OccasionSuggestion {
  const OccasionSuggestion(this.occasion, this.reason);
  final OutfitOccasion occasion;
  final String reason;
}

/// Uses local calendar titles only. No title leaves the device for styling.
OccasionSuggestion? suggestOccasion(
  List<CalendarEvent> events,
  DateTime today,
) {
  final ordered = [...events]..sort((a, b) => a.start.compareTo(b.start));
  for (final event in ordered) {
    final date = event.start.toLocal();
    if (date.year != today.year ||
        date.month != today.month ||
        date.day != today.day) {
      continue;
    }
    final title = event.title.replaceAll('İ', 'i').toLowerCase();
    const keywords = <OutfitOccasion, List<String>>{
      OutfitOccasion.formal: [
        'wedding',
        'gala',
        'ceremony',
        'graduation',
        'düğün',
        'tören',
        'mezuniyet',
      ],
      OutfitOccasion.business: [
        'meeting',
        'office',
        'interview',
        'client',
        'conference',
        'toplantı',
        'ofis',
        'mülakat',
        'müşteri',
        'konferans',
        'sunum',
      ],
      OutfitOccasion.sport: [
        'gym',
        'workout',
        'training',
        'run',
        'match',
        'spor',
        'antrenman',
        'koşu',
        'maç',
        'fitness',
      ],
      OutfitOccasion.casual: [
        'coffee',
        'cafe',
        'friends',
        'shopping',
        'kahve',
        'kafe',
        'arkadaş',
        'alışveriş',
      ],
    };
    for (final match in keywords.entries) {
      if (match.value.any(
        (word) => RegExp(
          '(^|[^\\p{L}])${RegExp.escape(word)}([^\\p{L}]|\$)',
          unicode: true,
        ).hasMatch(title),
      )) {
        return OccasionSuggestion(
          match.key,
          "Today's calendar includes a ${match.key.label.toLowerCase()} plan.",
        );
      }
    }
  }
  return null;
}
