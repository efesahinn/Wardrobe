import 'clothing_item.dart';
import 'clothing_metadata.dart';

/// Derives a display name only from metadata the user has confirmed.
String generatedClothingName({
  required String color,
  required ClothingCategory category,
  String? subcategory,
}) {
  final type =
      ClothingMetadataRules.normalizedOptionalText(subcategory) ??
      category.label;
  final name = '${color.trim()} $type';
  return name.length <= ClothingMetadataRules.maxNameLength
      ? name
      : name.substring(0, ClothingMetadataRules.maxNameLength).trimRight();
}
