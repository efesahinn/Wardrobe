import 'package:flutter/foundation.dart';

import 'calendar_service.dart';

class CalendarState extends ChangeNotifier {
  CalendarState(this.service);

  final CalendarService service;
  CalendarStatus status = CalendarStatus.disconnected;
  List<CalendarEvent> events = const [];
  bool loading = false;
  int _operation = 0;
  bool _connected = false;
  bool _disposed = false;

  bool get connected => _connected;

  Future<void> connect() => _load(requestPermission: true);

  Future<void> refresh() async {
    if (_connected) await _load(requestPermission: false);
  }

  Future<void> _load({required bool requestPermission}) async {
    final operation = ++_operation;
    loading = true;
    notifyListeners();
    CalendarResult result;
    try {
      result = requestPermission
          ? await service.connect()
          : await service.readToday();
    } catch (_) {
      result = const CalendarResult(CalendarStatus.error, []);
    }
    if (_disposed || operation != _operation) return;
    status = result.status;
    events = result.events;
    _connected =
        status == CalendarStatus.ready ||
        status == CalendarStatus.empty ||
        (!requestPermission && status == CalendarStatus.error);
    loading = false;
    notifyListeners();
  }

  void disconnect() {
    ++_operation;
    _connected = false;
    loading = false;
    status = CalendarStatus.disconnected;
    events = const [];
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
