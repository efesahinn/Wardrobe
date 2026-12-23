import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Stores the experimental Smart Generate v3 switch in its own small file
/// (`smart_generate_v3_settings.json`), separate from profile preferences.
/// Missing, unreadable or invalid settings mean "off".
class SmartGenerateV3SettingsStore {
  SmartGenerateV3SettingsStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider =
          directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async => File(
    '${(await _directoryProvider()).path}${Platform.pathSeparator}smart_generate_v3_settings.json',
  );

  Future<bool> loadEnabled() async {
    try {
      final file = await _file();
      if (!await file.exists()) return false;
      final data = jsonDecode(await file.readAsString());
      return data is Map && data['visualRanking'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> saveEnabled(bool enabled) async {
    final file = await _file();
    await file.writeAsString(
      jsonEncode({'visualRanking': enabled}),
      flush: true,
    );
  }
}
