import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../outfit_recommendations/domain/outfit_engine.dart';
import '../domain/profile_preferences.dart';

class FileProfileStore implements ProfileStore {
  FileProfileStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider =
          directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async =>
      File('${(await _directoryProvider()).path}/profile_preferences.json');

  @override
  Future<ProfilePreferences> load() async {
    final file = await _file();
    if (!await file.exists()) return const ProfilePreferences();
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map ||
          data['displayName'] is! String ||
          data['styles'] is! List) {
        return const ProfilePreferences();
      }
      final name = (data['displayName'] as String).trim();
      final styles = (data['styles'] as List)
          .whereType<String>()
          .map(
            (value) =>
                OutfitOccasion.values.where((item) => item.name == value),
          )
          .where((matches) => matches.isNotEmpty)
          .map((matches) => matches.first)
          .toSet();
      return ProfilePreferences(
        displayName: name.isEmpty ? 'You' : name,
        styles: Set.unmodifiable(styles),
      );
    } on FormatException {
      return const ProfilePreferences();
    }
  }

  @override
  Future<void> save(ProfilePreferences preferences) async {
    final file = await _file();
    await file.writeAsString(
      jsonEncode({
        'displayName': preferences.displayName.trim(),
        'styles': preferences.styles.map((style) => style.name).toList(),
      }),
      flush: true,
    );
  }
}
