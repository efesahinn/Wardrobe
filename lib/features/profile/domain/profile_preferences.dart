import '../../outfit_recommendations/domain/outfit_engine.dart';

class ProfilePreferences {
  const ProfilePreferences({this.displayName = 'You', this.styles = const {}});

  final String displayName;
  final Set<OutfitOccasion> styles;
}

abstract class ProfileStore {
  Future<ProfilePreferences> load();
  Future<void> save(ProfilePreferences preferences);
}
