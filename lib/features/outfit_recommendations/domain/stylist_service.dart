import '../../wardrobe/domain/clothing_item.dart';
import '../../weather/domain/weather.dart';

class StylistOutfit {
  const StylistOutfit(this.items, this.explanation);
  final List<ClothingItem> items;
  final String explanation;
}

abstract class StylistService {
  bool get isAvailable;
  Future<List<StylistOutfit>> recommend({
    required String prompt,
    required List<ClothingItem> wardrobe,
    CurrentWeather? weather,
  });
}

class UnavailableStylistService implements StylistService {
  const UnavailableStylistService();
  @override
  bool get isAvailable => false;
  @override
  Future<List<StylistOutfit>> recommend({
    required String prompt,
    required List<ClothingItem> wardrobe,
    CurrentWeather? weather,
  }) => Future.error(StateError('AI Stylist is not configured.'));
}
