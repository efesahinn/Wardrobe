import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardrobe_plus/features/wardrobe/data/development_clothing_analysis_service.dart';
import 'package:wardrobe_plus/features/wardrobe/data/in_memory_wardrobe_repository.dart';
import 'package:wardrobe_plus/features/wardrobe/data/local_image_quality_service.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_analysis_service.dart';
import 'package:wardrobe_plus/features/wardrobe/domain/clothing_item.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/screens/clothing_form_screen.dart';
import 'package:wardrobe_plus/features/wardrobe/presentation/screens/wardrobe_screen.dart';

class RecordingUploadAnalysisService implements ClothingAnalysisService {
  RecordingUploadAnalysisService({required this.suggestion, this.pending});

  final ClothingAnalysisSuggestion suggestion;
  final Future<ClothingAnalysisSuggestion>? pending;
  int calls = 0;

  @override
  bool get isDevelopmentStub => false;

  @override
  bool get requiresPhotoUploadConsent => true;

  @override
  Future<ClothingAnalysisSuggestion> analyze(String imagePath) async {
    calls++;
    final response = pending;
    if (response != null) return response;
    return suggestion;
  }
}

class _RetryAnalysisService implements ClothingAnalysisService {
  int calls = 0;
  @override
  bool get isDevelopmentStub => false;
  @override
  bool get requiresPhotoUploadConsent => true;
  @override
  Future<ClothingAnalysisSuggestion> analyze(String imagePath) async {
    calls++;
    if (calls == 1) throw TimeoutException('late response');
    return const ClothingAnalysisSuggestion(
      category: ClothingCategory.tops,
      color: 'Blue',
      season: ClothingSeason.summer,
    );
  }
}

Future<void> choose(WidgetTester tester, String label, String option) async {
  final field = find.byWidgetPredicate(
    (widget) =>
        widget is DropdownButtonFormField &&
        widget.decoration.labelText == label,
  );
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

Future<void> confirmMetadata(WidgetTester tester) async {
  final button = find.text('Confirm metadata');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  const suggestion = ClothingAnalysisSuggestion(
    category: ClothingCategory.tops,
    color: 'Blue',
    season: ClothingSeason.summer,
  );

  Future<ImageQualityReport> cleanPhoto(String path) async =>
      ImageQualityReport(width: 1200, height: 1200, issues: const []);

  testWidgets('development stub suggestions are labeled, editable, and saved', (
    tester,
  ) async {
    final repository = InMemoryWardrobeRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: ClothingFormScreen(
          repository: repository,
          pickImage: () async => '/stub-photo.jpg',
          checkImageQuality: cleanPhoto,
          analysisService: const DevelopmentClothingAnalysisService(
            suggestion: ClothingAnalysisSuggestion(
              category: ClothingCategory.tops,
              subcategory: 'T-shirt',
              color: 'Blue',
              style: 'Casual',
              season: ClothingSeason.summer,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Choose gallery image'));
    await tester.pumpAndSettle();

    expect(find.text('Review clothing metadata'), findsOneWidget);
    expect(
      find.text(
        'Development stub: these are sample test values, not real AI predictions.',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextFormField, 'T-shirt'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Blue'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Casual'), findsOneWidget);
    expect(find.text('Size (optional)'), findsNothing);

    await enter(tester, 'Color', 'Navy');
    await enter(tester, 'Style (optional)', 'Smart casual');
    await confirmMetadata(tester);

    expect(find.text('Add clothing'), findsOneWidget);
    expect(find.text('Size (optional)'), findsOneWidget);
    await choose(tester, 'Size (optional)', 'M');
    final save = find.text('Save clothing');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    final item = (await repository.getAll()).single;
    expect(item.name, 'Navy T-Shirt');
    expect(item.category, ClothingCategory.tops);
    expect(item.subcategory, 'T-shirt');
    expect(item.color, 'Navy');
    expect(item.style, 'Smart casual');
    expect(item.season, ClothingSeason.summer);
    expect(item.size, 'M');
    expect(item.imageReference, '/stub-photo.jpg');
  });

  testWidgets('unavailable analysis keeps the complete manual path usable', (
    tester,
  ) async {
    final repository = InMemoryWardrobeRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: ClothingFormScreen(
          repository: repository,
          pickImage: () async => '/manual-photo.jpg',
          checkImageQuality: cleanPhoto,
        ),
      ),
    );

    await tester.tap(find.text('Choose gallery image'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Automated analysis is unavailable. Enter the metadata manually to continue.',
      ),
      findsOneWidget,
    );
    expect(find.text('Remove image'), findsNothing);

    await choose(tester, 'Category', 'Outerwear');
    await enter(tester, 'Subcategory (optional)', 'Rain jacket');
    await enter(tester, 'Color', 'Olive');
    await enter(tester, 'Style (optional)', 'Outdoor');
    await choose(tester, 'Season', 'Autumn');
    await confirmMetadata(tester);

    expect(find.text('Remove image'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Rain jacket'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Olive'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Outdoor'), findsOneWidget);
    final save = find.text('Save clothing');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect((await repository.getAll()).single.name, 'Olive Rain Jacket');
  });

  testWidgets('declined upload consent never sends the selected photo', (
    tester,
  ) async {
    final service = RecordingUploadAnalysisService(
      suggestion: const ClothingAnalysisSuggestion(
        category: ClothingCategory.tops,
        color: 'Blue',
        season: ClothingSeason.summer,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ClothingFormScreen(
          repository: InMemoryWardrobeRepository(),
          pickImage: () async => '/private-photo.jpg',
          checkImageQuality: cleanPhoto,
          analysisService: service,
        ),
      ),
    );

    await tester.tap(find.text('Choose gallery image'));
    await tester.pumpAndSettle();
    expect(find.text('Upload photo for analysis?'), findsOneWidget);
    expect(find.textContaining('Google Gemini'), findsOneWidget);

    await tester.tap(find.text('Use manual entry'));
    await tester.pumpAndSettle();
    expect(service.calls, 0);
    expect(
      find.text(
        'Your photo was not uploaded. Enter the metadata manually to continue.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('analysis shows progress and blocks another photo request', (
    tester,
  ) async {
    final analysis = Completer<ClothingAnalysisSuggestion>();
    final service = RecordingUploadAnalysisService(
      suggestion: suggestion,
      pending: analysis.future,
    );
    var selections = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ClothingFormScreen(
          repository: InMemoryWardrobeRepository(),
          pickImage: () async {
            selections++;
            return '/selected.jpg';
          },
          checkImageQuality: cleanPhoto,
          analysisService: service,
        ),
      ),
    );

    final selectPhoto = find.text('Choose gallery image');
    await tester.tap(selectPhoto);
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(service.calls, 0);
    await tester.tap(find.text('Allow upload'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Analyzing your clothing...'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(selectPhoto);
    await tester.pump();
    expect(selections, 1);
    expect(service.calls, 1);

    analysis.complete(suggestion);
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Review clothing metadata'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Blue'), findsOneWidget);
  });

  testWidgets('failed analysis explains the failure and permits manual input', (
    tester,
  ) async {
    final analysis = Completer<ClothingAnalysisSuggestion>();
    final service = RecordingUploadAnalysisService(
      suggestion: suggestion,
      pending: analysis.future,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ClothingFormScreen(
          repository: InMemoryWardrobeRepository(),
          pickImage: () async => '/selected.jpg',
          checkImageQuality: cleanPhoto,
          analysisService: service,
        ),
      ),
    );

    await tester.tap(find.text('Choose gallery image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow upload'));
    await tester.pump();
    analysis.completeError(StateError('Service unavailable'));
    await tester.pumpAndSettle();

    expect(service.calls, 1);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Try Again'), findsOneWidget);
    expect(find.text('Enter Details Manually'), findsOneWidget);
    await tester.tap(find.text('Enter Details Manually'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'We could not analyze this photo. Enter the metadata manually to continue.',
      ),
      findsOneWidget,
    );
    await choose(tester, 'Category', 'Tops');
    await enter(tester, 'Color', 'Green');
    await choose(tester, 'Season', 'Summer');
    await confirmMetadata(tester);
    expect(find.widgetWithText(TextFormField, 'Green'), findsOneWidget);
    expect(find.text('Remove image'), findsOneWidget);
  });

  testWidgets(
    'slow analysis shows honest notice and cannot be submitted twice',
    (tester) async {
      final pending = Completer<ClothingAnalysisSuggestion>();
      final service = RecordingUploadAnalysisService(
        suggestion: suggestion,
        pending: pending.future,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ClothingFormScreen(
            repository: InMemoryWardrobeRepository(),
            pickImage: () async => '/slow.jpg',
            checkImageQuality: cleanPhoto,
            analysisService: service,
          ),
        ),
      );
      await tester.tap(find.text('Choose gallery image'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow upload'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 9));
      expect(find.text('This is taking longer than usual.'), findsOneWidget);
      await tester.tap(find.text('Choose gallery image'));
      await tester.pump();
      expect(service.calls, 1);
      pending.complete(suggestion);
      await tester.pumpAndSettle();
      expect(find.text('This is taking longer than usual.'), findsNothing);
    },
  );

  testWidgets('manual retry repeats consent and accepts the later suggestion', (
    tester,
  ) async {
    final service = _RetryAnalysisService();
    await tester.pumpWidget(
      MaterialApp(
        home: ClothingFormScreen(
          repository: InMemoryWardrobeRepository(),
          pickImage: () async => '/retry.jpg',
          checkImageQuality: cleanPhoto,
          analysisService: service,
        ),
      ),
    );
    await tester.tap(find.text('Choose gallery image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow upload'));
    await tester.pumpAndSettle();
    expect(find.textContaining('timed out'), findsOneWidget);
    await tester.tap(find.text('Try Again'));
    await tester.pumpAndSettle();
    expect(service.calls, 1);
    expect(find.text('Upload photo for analysis?'), findsOneWidget);
    await tester.tap(find.text('Allow upload'));
    await tester.pumpAndSettle();
    expect(service.calls, 2);
    expect(find.text('Review clothing metadata'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Blue'), findsOneWidget);
  });

  testWidgets('recovered photo needs quality approval and upload consent', (
    tester,
  ) async {
    final repository = InMemoryWardrobeRepository();
    final service = RecordingUploadAnalysisService(suggestion: suggestion);
    const recoveredPhoto = '/recovered.jpg';
    var recoveryCalls = 0;
    final checkedPhotos = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WardrobeScreen(
            repository: repository,
            retrieveLostPhoto: () async {
              recoveryCalls++;
              return recoveredPhoto;
            },
            checkImageQuality: (path) async {
              checkedPhotos.add(path);
              return ImageQualityReport(
                width: 1200,
                height: 1200,
                issues: const [ImageQualityIssue.tooDark],
              );
            },
            analysisService: service,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final review = find.text('Review recovered photo');
    expect(review, findsOneWidget);
    expect(recoveryCalls, 1);
    expect(checkedPhotos, isEmpty);
    expect(service.calls, 0);
    await tester.tap(review);
    await tester.pumpAndSettle();

    expect(checkedPhotos, [recoveredPhoto]);
    expect(find.text('Check photo quality'), findsOneWidget);
    expect(find.text('Upload photo for analysis?'), findsNothing);
    expect(service.calls, 0);
    await tester.tap(find.text('Use anyway'));
    await tester.pumpAndSettle();

    expect(find.text('Upload photo for analysis?'), findsOneWidget);
    expect(service.calls, 0);
    await tester.tap(find.text('Allow upload'));
    await tester.pumpAndSettle();
    expect(service.calls, 1);
    await confirmMetadata(tester);
    expect(find.byKey(const ValueKey('photo-quality-warning')), findsOneWidget);

    await enter(tester, 'Name', 'Recovered shirt');
    final save = find.text('Save clothing');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect((await repository.getAll()).single.imageReference, recoveredPhoto);
    expect(review, findsNothing);
    expect(recoveryCalls, 1);
  });

  testWidgets('failed photo recovery leaves regular clothing entry available', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WardrobeScreen(
            repository: InMemoryWardrobeRepository(),
            retrieveLostPhoto: () async => throw StateError('Recovery failed'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Review recovered photo'), findsNothing);
    expect(
      find.text('Could not recover the previous photo. Choose it again.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Add clothing'));
    await tester.pumpAndSettle();
    expect(find.text('Choose gallery image'), findsOneWidget);
  });

  testWidgets(
    'editing keeps existing metadata until AI suggestions are explicitly applied',
    (tester) async {
      final repository = InMemoryWardrobeRepository();
      final item = await repository.create(
        name: 'White shirt',
        category: ClothingCategory.tops,
        subcategory: 'Oxford shirt',
        color: 'White',
        style: 'Business',
        season: ClothingSeason.allSeasons,
        size: 'M',
      );
      final service = RecordingUploadAnalysisService(
        suggestion: const ClothingAnalysisSuggestion(
          category: ClothingCategory.outerwear,
          subcategory: 'Rain jacket',
          color: 'Olive',
          style: 'Outdoor',
          season: ClothingSeason.autumn,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ClothingFormScreen(
            repository: repository,
            item: item,
            pickImage: () async => '/replacement.jpg',
            checkImageQuality: cleanPhoto,
            analysisService: service,
          ),
        ),
      );

      await tester.tap(find.text('Choose gallery image'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow upload'));
      await tester.pumpAndSettle();

      expect(service.calls, 1);
      expect(
        find.widgetWithText(TextFormField, 'Oxford shirt'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextFormField, 'White'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Business'), findsOneWidget);
      expect(find.text('Apply AI suggestions'), findsOneWidget);

      await tester.tap(find.text('Apply AI suggestions'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Rain jacket'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Olive'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Outdoor'), findsOneWidget);

      await confirmMetadata(tester);
      expect(find.text('Edit clothing'), findsOneWidget);
      expect(find.text('M'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Olive'), findsOneWidget);
    },
  );

  testWidgets(
    'editing preserves empty optional metadata without applying suggestions',
    (tester) async {
      final repository = InMemoryWardrobeRepository();
      final item = await repository.create(
        name: 'Plain shirt',
        category: ClothingCategory.tops,
        color: 'White',
        season: ClothingSeason.allSeasons,
        size: 'M',
      );
      final service = RecordingUploadAnalysisService(
        suggestion: const ClothingAnalysisSuggestion(
          category: ClothingCategory.outerwear,
          subcategory: 'Rain jacket',
          color: 'Olive',
          style: 'Outdoor',
          season: ClothingSeason.autumn,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ClothingFormScreen(
            repository: repository,
            item: item,
            pickImage: () async => '/replacement.jpg',
            checkImageQuality: cleanPhoto,
            analysisService: service,
          ),
        ),
      );

      await tester.tap(find.text('Choose gallery image'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow upload'));
      await tester.pumpAndSettle();

      TextFormField field(String label) => tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, label),
      );
      expect(field('Subcategory (optional)').controller!.text, isEmpty);
      expect(field('Color').controller!.text, 'White');
      expect(field('Style (optional)').controller!.text, isEmpty);
      expect(find.text('Rain jacket'), findsNothing);
      expect(find.text('Outdoor'), findsNothing);

      await confirmMetadata(tester);
      final save = find.text('Save clothing');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      final saved = (await repository.getAll()).single;
      expect(saved.category, ClothingCategory.tops);
      expect(saved.subcategory, isNull);
      expect(saved.color, 'White');
      expect(saved.style, isNull);
      expect(saved.season, ClothingSeason.allSeasons);
      expect(saved.size, 'M');
    },
  );
}
