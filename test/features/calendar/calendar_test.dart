import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/calendar/data/device_calendar_service.dart';
import 'package:wardrobe_plus/features/calendar/domain/calendar_service.dart';
import 'package:wardrobe_plus/features/calendar/domain/calendar_state.dart';
import 'package:wardrobe_plus/features/calendar/presentation/widgets/today_schedule_card.dart';

class FakeCalendar implements CalendarService {
  int connects = 0;
  int reads = 0;
  CalendarResult result = const CalendarResult(CalendarStatus.empty, []);
  @override
  Future<CalendarResult> connect() async {
    connects++;
    return result;
  }

  @override
  Future<CalendarResult> readToday() async {
    reads++;
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('iOS is safely unsupported without invoking the channel', () async {
    const service = DeviceCalendarService(platform: TargetPlatform.iOS);
    expect((await service.connect()).status, CalendarStatus.unsupported);
  });

  test(
    'channel failure is an error and missing plugin is unsupported',
    () async {
      const channel = MethodChannel('wardrobe_plus/calendar/failure');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'provider_error'),
      );
      const service = DeviceCalendarService(
        channel: channel,
        platform: TargetPlatform.android,
      );
      expect((await service.connect()).status, CalendarStatus.error);
      messenger.setMockMethodCallHandler(channel, null);
      expect((await service.connect()).status, CalendarStatus.unsupported);
    },
  );

  test('Android channel parses all-day and timed instances', () async {
    const channel = MethodChannel('wardrobe_plus/calendar/test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return {
        'status': 'ok',
        'events': [
          {'title': 'Meeting', 'begin': 1000, 'end': 2000, 'allDay': false},
          {'title': 'Holiday', 'begin': 0, 'end': 86400000, 'allDay': true},
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const service = DeviceCalendarService(
      channel: channel,
      platform: TargetPlatform.android,
    );
    final result = await service.connect();
    expect(result.status, CalendarStatus.ready);
    expect(result.events.map((event) => event.title), ['Meeting', 'Holiday']);
    expect(result.events.last.allDay, isTrue);
    await service.readToday();
    expect(methods, ['connect', 'readToday']);
  });

  testWidgets(
    'permission starts only after tap; refresh and disconnect clear local events',
    (tester) async {
      final service = FakeCalendar();
      final state = CalendarState(service);
      addTearDown(state.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TodayScheduleCard(state: state)),
        ),
      );
      expect(service.connects, 0);
      expect(find.text("Today's Schedule"), findsOneWidget);
      service.result = CalendarResult(CalendarStatus.ready, [
        CalendarEvent(
          title: 'Meeting',
          start: DateTime(2026, 12, 15, 9),
          end: DateTime(2026, 12, 15, 10),
          allDay: false,
        ),
        CalendarEvent(
          title: 'Holiday',
          start: DateTime(2026, 12, 15),
          end: DateTime(2026, 12, 16),
          allDay: true,
        ),
      ]);
      await tester.tap(find.text('Connect calendar'));
      await tester.pumpAndSettle();
      expect(service.connects, 1);
      expect(find.textContaining('Meeting'), findsOneWidget);
      expect(find.text('Holiday · All day'), findsOneWidget);
      await tester.tap(find.text('Refresh schedule'));
      await tester.pumpAndSettle();
      expect(service.reads, 1);
      await tester.tap(find.text('Disconnect calendar'));
      await tester.pumpAndSettle();
      expect(state.status, CalendarStatus.disconnected);
      expect(state.events, isEmpty);
      expect(service.reads, 1);
    },
  );

  testWidgets('denied and empty states are distinct', (tester) async {
    final service = FakeCalendar()
      ..result = const CalendarResult(CalendarStatus.denied, []);
    final state = CalendarState(service);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TodayScheduleCard(state: state)),
      ),
    );
    await tester.tap(find.text('Connect calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Calendar access was denied.'), findsOneWidget);
    service.result = const CalendarResult(CalendarStatus.empty, []);
    await tester.tap(find.text('Connect calendar'));
    await tester.pumpAndSettle();
    expect(find.text('No events today.'), findsOneWidget);
  });

  testWidgets('unsupported and provider errors have clear messages', (
    tester,
  ) async {
    final service = FakeCalendar()
      ..result = const CalendarResult(CalendarStatus.unsupported, []);
    final state = CalendarState(service);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TodayScheduleCard(state: state)),
      ),
    );
    await tester.tap(find.text('Connect calendar'));
    await tester.pumpAndSettle();
    expect(
      find.text('Calendar is unavailable on this platform.'),
      findsOneWidget,
    );
    state.disconnect();
    service.result = const CalendarResult(CalendarStatus.error, []);
    await tester.pump();
    await tester.tap(find.text('Connect calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load today’s events.'), findsOneWidget);
  });
}
