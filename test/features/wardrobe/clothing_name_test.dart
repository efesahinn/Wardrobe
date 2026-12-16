import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/data/local_image_quality_service.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_name.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/screens/clothing_form_screen.dart';

void main() {
  test('name uses confirmed color, subcategory, then category', () {
    expect(
      generatedClothingName(
        color: ' Blue ',
        category: ClothingCategory.tops,
        subcategory: ' T-shirt ',
      ),
      'Blue T-Shirt',
    );
    expect(
      generatedClothingName(
        color: 'Blue',
        category: ClothingCategory.tops,
        subcategory: '  ',
      ),
      'Blue Top',
    );
    expect(
      generatedClothingName(
        color: 'C' * 40,
        category: ClothingCategory.tops,
        subcategory: 'S' * 40,
      ).length,
      80,
    );
  });

  test('descriptive names use English clothing and color terms', () {
    final examples = [
      ('blue', ClothingCategory.tops, 't-shirt', 'Blue T-Shirt'),
      ('black', ClothingCategory.bottoms, 'jeans', 'Black Jeans'),
      ('grey', ClothingCategory.tops, 'hoodie', 'Grey Hoodie'),
      ('white', ClothingCategory.shoes, 'sneakers', 'White Sneakers'),
      ('dark green', ClothingCategory.tops, 'sweater', 'Dark Green Sweater'),
      ('beige', ClothingCategory.outerwear, 'jacket', 'Beige Jacket'),
      ('gri', ClothingCategory.tops, 'kapüşonlu', 'Grey Hoodie'),
    ];
    for (final (color, category, subcategory, expected) in examples) {
      expect(
        generatedClothingName(
          color: color,
          category: category,
          subcategory: subcategory,
        ),
        expected,
      );
    }
  });

  testWidgets('manual metadata confirmation can save without entering a name', (
    tester,
  ) async {
    final repository = InMemoryWardrobeRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: ClothingFormScreen(
          repository: repository,
          pickImage: () async => '/sample.jpg',
          checkImageQuality: (_) async =>
              ImageQualityReport(width: 1200, height: 1200, issues: const []),
        ),
      ),
    );
    await tester.tap(find.text('Choose gallery image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Category').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tops').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Subcategory (optional)'),
      'T-shirt',
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Color'), 'Blue');
    await tester.ensureVisible(find.text('Season').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Season').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Summer').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Confirm metadata'));
    await tester.tap(find.text('Confirm metadata'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.widgetWithText(TextFormField, 'Name'))
          .controller!
          .text,
      isEmpty,
    );
    await tester.ensureVisible(find.text('Save clothing'));
    await tester.tap(find.text('Save clothing'));
    await tester.pumpAndSettle();
    expect((await repository.getAll()).single.name, 'Blue T-Shirt');
  });

  testWidgets('clearing an existing name keeps the saved record name', (
    tester,
  ) async {
    final repository = InMemoryWardrobeRepository();
    final item = await repository.create(
      name: 'Original shirt',
      category: ClothingCategory.tops,
      color: 'Blue',
      season: ClothingSeason.summer,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ClothingFormScreen(repository: repository, item: item),
      ),
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), '   ');
    await tester.ensureVisible(find.text('Save clothing'));
    await tester.tap(find.text('Save clothing'));
    await tester.pumpAndSettle();
    expect((await repository.getById(item.id))!.name, 'Original shirt');
  });
}
