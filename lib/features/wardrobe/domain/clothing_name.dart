import 'clothing_item.dart';
import 'clothing_metadata.dart';

/// Derives a display name only from metadata the user has confirmed.
String generatedClothingName({
  required String color,
  required ClothingCategory category,
  String? subcategory,
}) {
  final rawType = ClothingMetadataRules.normalizedOptionalText(subcategory);
  final type = rawType == null
      ? switch (category) {
          ClothingCategory.tops => 'Top',
          ClothingCategory.bottoms => 'Pants',
          ClothingCategory.dresses => 'Dress',
          ClothingCategory.outerwear => 'Jacket',
          ClothingCategory.shoes => 'Shoes',
          ClothingCategory.accessories => 'Accessory',
        }
      : _englishType(rawType);
  final englishColor = _englishWords(color);
  final description =
      type.toLowerCase().startsWith('${englishColor.toLowerCase()} ')
      ? type
      : '$englishColor $type';
  final name = description.trim();
  return name.length <= ClothingMetadataRules.maxNameLength
      ? name
      : name.substring(0, ClothingMetadataRules.maxNameLength).trimRight();
}

String _englishType(String value) {
  const commonTypes = {
    't shirt': 'T-Shirt',
    'tshirt': 'T-Shirt',
    'tee': 'T-Shirt',
    'tişört': 'T-Shirt',
    'tops': 'Top',
    'bottoms': 'Pants',
    'dresses': 'Dress',
    'outerwear': 'Jacket',
    'accessories': 'Accessory',
    'kot': 'Jeans',
    'kot pantolon': 'Jeans',
    'pantolon': 'Pants',
    'elbise': 'Dress',
    'ayakkabı': 'Shoes',
    'spor ayakkabı': 'Sneakers',
    'kapüşonlu': 'Hoodie',
    'kazak': 'Sweater',
    'ceket': 'Jacket',
  };
  return commonTypes[value.trim().toLowerCase()] ?? _englishWords(value);
}

String _englishWords(String value) => value
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ')
    .split(' ')
    .map(
      (word) => word
          .split('-')
          .map((part) {
            final lower = part.toLowerCase();
            const colors = {
              'gray': 'Grey',
              'gri': 'Grey',
              'mavi': 'Blue',
              'siyah': 'Black',
              'beyaz': 'White',
              'yeşil': 'Green',
              'bej': 'Beige',
              'koyu': 'Dark',
            };
            return colors[lower] ??
                (lower.isEmpty
                    ? ''
                    : '${lower[0].toUpperCase()}${lower.substring(1)}');
          })
          .join('-'),
    )
    .join(' ');
