import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/calendar_service.dart';

class DeviceCalendarService implements CalendarService {
  const DeviceCalendarService({
    MethodChannel channel = const MethodChannel('wardrobe_plus/calendar'),
    TargetPlatform? platform,
  }) : this._(channel, platform);

  const DeviceCalendarService._(this._channel, this._platform);

  final MethodChannel _channel;
  final TargetPlatform? _platform;

  @override
  Future<CalendarResult> connect() => _call('connect');

  @override
  Future<CalendarResult> readToday() => _call('readToday');

  Future<CalendarResult> _call(String method) async {
    if ((_platform ?? defaultTargetPlatform) != TargetPlatform.android) {
      return const CalendarResult(CalendarStatus.unsupported, []);
    }
    try {
      final response = await _channel.invokeMapMethod<String, dynamic>(method);
      final status = switch (response?['status']) {
        'ok' => CalendarStatus.ready,
        'denied' => CalendarStatus.denied,
        'unsupported' => CalendarStatus.unsupported,
        _ => CalendarStatus.error,
      };
      if (status != CalendarStatus.ready) {
        return CalendarResult(status, const []);
      }
      final rawEvents = response?['events'];
      if (rawEvents is! List) {
        return const CalendarResult(CalendarStatus.error, []);
      }
      final events = <CalendarEvent>[];
      for (final raw in rawEvents) {
        if (raw is! Map ||
            raw['title'] is! String ||
            raw['begin'] is! int ||
            raw['end'] is! int ||
            raw['allDay'] is! bool) {
          return const CalendarResult(CalendarStatus.error, []);
        }
        events.add(
          CalendarEvent(
            title: raw['title'] as String,
            start: DateTime.fromMillisecondsSinceEpoch(raw['begin'] as int),
            end: DateTime.fromMillisecondsSinceEpoch(raw['end'] as int),
            allDay: raw['allDay'] as bool,
          ),
        );
      }
      return CalendarResult(
        events.isEmpty ? CalendarStatus.empty : CalendarStatus.ready,
        List.unmodifiable(events),
      );
    } on MissingPluginException {
      return const CalendarResult(CalendarStatus.unsupported, []);
    } on PlatformException catch (error) {
      return CalendarResult(
        error.code == 'denied'
            ? CalendarStatus.denied
            : error.code == 'unsupported'
            ? CalendarStatus.unsupported
            : CalendarStatus.error,
        const [],
      );
    } catch (_) {
      return const CalendarResult(CalendarStatus.error, []);
    }
  }
}
