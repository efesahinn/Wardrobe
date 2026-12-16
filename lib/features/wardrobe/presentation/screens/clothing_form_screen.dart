import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../../../core/network/ai_failure.dart';
import '../../data/local_image_quality_service.dart';
import '../../domain/clothing_analysis_service.dart';
import '../../domain/clothing_item.dart';
import '../../domain/clothing_metadata.dart';
import '../../domain/clothing_name.dart';
import '../../domain/wardrobe_repository.dart';
import '../gallery_image_picker.dart';
import '../widgets/clothing_image.dart';
import '../widgets/clothing_page_layout.dart';
import 'clothing_metadata_review_screen.dart';

enum _PhotoQualityChoice { retry, useAnyway, cancel }

enum _AnalysisFailureChoice { retry, manual }

class ClothingFormScreen extends StatefulWidget {
  const ClothingFormScreen({
    super.key,
    required this.repository,
    this.item,
    this.recoveredPhotoPath,
    this.pickImage = pickGalleryImage,
    this.takePhoto = takeCameraPhoto,
    this.checkImageQuality = checkLocalImageQuality,
    this.analysisService = const UnavailableClothingAnalysisService(),
  });
  final WardrobeRepository repository;
  final ClothingItem? item;
  final String? recoveredPhotoPath;
  final PickClothingImage pickImage;
  final PickClothingImage takePhoto;
  final CheckClothingImageQuality checkImageQuality;
  final ClothingAnalysisService analysisService;

  @override
  State<ClothingFormScreen> createState() => _ClothingFormScreenState();
}

class _ClothingFormScreenState extends State<ClothingFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _color;
  late final TextEditingController _size;
  late final TextEditingController _subcategory;
  late final TextEditingController _style;
  ClothingCategory? _category;
  ClothingSeason? _season;
  String? _image;
  List<ImageQualityIssue> _imageQualityWarnings = const [];
  String? _error;
  bool _saving = false;
  bool _picking = false;
  bool _analyzing = false;
  bool _analysisTakingLong = false;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _name = TextEditingController(text: item?.name);
    _color = TextEditingController(text: item?.color);
    _size = TextEditingController(text: item?.size);
    _subcategory = TextEditingController(text: item?.subcategory);
    _style = TextEditingController(text: item?.style);
    _category = item?.category;
    _season = item?.season;
    _image = item?.imageReference;

    final recoveredPhoto = widget.recoveredPhotoPath;
    if (recoveredPhoto != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pickAndReviewPhoto(() async => recoveredPhoto);
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _color.dispose();
    _size.dispose();
    _subcategory.dispose();
    _style.dispose();
    super.dispose();
  }

  void _updateCategory(ClothingCategory? category) {
    if (category != null &&
        ClothingMetadataRules.validateSize(category, _size.text) != null) {
      _size.clear();
    }
    _category = category;
  }

  Widget _buildSizeField(bool busy) {
    final category = _category;
    if (category?.sizeInputType == ClothingSizeInputType.alpha) {
      final normalized = ClothingMetadataRules.normalizedSize(
        category!,
        _size.text,
      );
      final selected = ClothingMetadataRules.topSizes.contains(normalized)
          ? normalized!
          : '';
      return DropdownButtonFormField<String>(
        key: ValueKey('size-${category.name}'),
        initialValue: selected,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Size (optional)'),
        items: [
          const DropdownMenuItem(value: '', child: Text('Not specified')),
          for (final size in ClothingMetadataRules.topSizes)
            DropdownMenuItem(value: size, child: Text(size)),
        ],
        onChanged: busy
            ? null
            : (value) => setState(() => _size.text = value ?? ''),
        validator: (value) =>
            ClothingMetadataRules.validateSize(category, value),
      );
    }

    final (hint, keyboardType) = switch (category?.sizeInputType) {
      ClothingSizeInputType.bottoms => (
        'Examples: 32 or W32/L34',
        TextInputType.text,
      ),
      ClothingSizeInputType.euShoes => (
        'EU size, for example 42 or 42.5',
        const TextInputType.numberWithOptions(decimal: true),
      ),
      _ => ('Enter a size if applicable', TextInputType.text),
    };
    return TextFormField(
      key: ValueKey('size-${category?.name ?? 'none'}'),
      controller: _size,
      enabled: !busy,
      maxLength: ClothingMetadataRules.maxSizeLength,
      keyboardType: keyboardType,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(labelText: 'Size (optional)', hintText: hint),
      validator: (value) => category == null
          ? null
          : ClothingMetadataRules.validateSize(category, value),
    );
  }

  Future<_PhotoQualityChoice?> _showQualityWarnings(
    ImageQualityReport report, {
    required bool? fromCamera,
  }) => showDialog<_PhotoQualityChoice>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Check photo quality'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('We noticed the following potential issues:'),
          const SizedBox(height: 8),
          for (final issue in report.issues)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('• ${issue.message}'),
            ),
          const SizedBox(height: 4),
          const Text(
            'These checks are only guidance. You can still use the photo.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _PhotoQualityChoice.cancel),
          child: const Text('Cancel'),
        ),
        if (fromCamera != null)
          TextButton(
            onPressed: () => Navigator.pop(context, _PhotoQualityChoice.retry),
            child: Text(fromCamera ? 'Retake' : 'Choose another'),
          ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, _PhotoQualityChoice.useAnyway),
          child: const Text('Use anyway'),
        ),
      ],
    ),
  );

  Future<void> _pickAndReviewPhoto(
    PickClothingImage picker, {
    bool? fromCamera,
  }) async {
    if (_picking || _saving) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      while (mounted) {
        final path = await picker();
        if (!mounted || path == null) return;

        ImageQualityReport? report;
        try {
          report = await widget.checkImageQuality(path);
        } catch (_) {
          // Let the user review the photo when the local check fails.
        }
        if (!mounted) return;
        if (report != null && report.hasWarnings) {
          final choice = await _showQualityWarnings(
            report,
            fromCamera: fromCamera,
          );
          if (!mounted) return;
          if (choice == _PhotoQualityChoice.retry) continue;
          if (choice != _PhotoQualityChoice.useAnyway) return;
        }

        final confirmed = await _reviewPhoto(path, report?.issues ?? const []);
        if (confirmed && mounted && report == null) {
          setState(() {
            _error =
                'Photo selected, but its quality could not be checked locally.';
          });
        }
        return;
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = switch (fromCamera) {
            true =>
              'Could not open the camera. Check camera access and try again.',
            false =>
              'Could not open the gallery. Check photo access and try again.',
            null => 'Could not review the recovered photo. Choose it again.',
          },
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<bool> _reviewPhoto(
    String path,
    List<ImageQualityIssue> qualityWarnings,
  ) async {
    ClothingAnalysisSuggestion? suggestion;
    final requiresConsent = widget.analysisService.requiresPhotoUploadConsent;
    final allowAnalysis =
        !requiresConsent || await _showPhotoUploadConsent() == true;
    if (!mounted) return false;

    var analysisStatus = ClothingAnalysisStatus.manual;
    if (allowAnalysis) {
      while (mounted) {
        final stopwatch = Stopwatch()..start();
        setState(() {
          _analyzing = true;
          _analysisTakingLong = false;
        });
        final slowNotice = Timer(const Duration(seconds: 8), () {
          if (mounted && _analyzing) {
            setState(() => _analysisTakingLong = true);
          }
        });
        AiFailureKind? failure;
        try {
          suggestion = await widget.analysisService.analyze(path);
          analysisStatus = suggestion == null
              ? ClothingAnalysisStatus.unavailable
              : ClothingAnalysisStatus.suggested;
          if (suggestion == null) failure = AiFailureKind.server;
        } on TimeoutException {
          failure = AiFailureKind.timeout;
        } on SocketException {
          failure = AiFailureKind.network;
        } on http.ClientException {
          failure = AiFailureKind.network;
        } on AiHttpException catch (error) {
          failure = error.kind;
        } on FormatException {
          failure = AiFailureKind.invalidResponse;
        } catch (_) {
          failure = AiFailureKind.server;
        } finally {
          slowNotice.cancel();
          if (mounted) {
            setState(() {
              _analyzing = false;
              _analysisTakingLong = false;
            });
          }
        }
        if (!mounted) return false;
        if (failure == null) {
          logAiCompletion('clothing', stopwatch.elapsedMilliseconds);
          break;
        }
        if (!requiresConsent && suggestion == null) {
          logAiFallback(
            'clothing',
            'service_unavailable',
            elapsedMs: stopwatch.elapsedMilliseconds,
          );
          break;
        }
        analysisStatus = ClothingAnalysisStatus.failed;
        final choice = await _showAnalysisFailure(failure);
        if (!mounted) return false;
        if (choice != _AnalysisFailureChoice.retry) {
          logAiFallback(
            'clothing',
            failure.name,
            elapsedMs: stopwatch.elapsedMilliseconds,
          );
          break;
        }
        if (requiresConsent && await _showPhotoUploadConsent() != true) {
          logAiFallback('clothing', 'consent_declined');
          analysisStatus = ClothingAnalysisStatus.manual;
          break;
        }
      }
    } else {
      logAiFallback('clothing', 'consent_declined');
    }
    if (!mounted) return false;
    final confirmed = await Navigator.of(context)
        .push<ConfirmedClothingMetadata>(
          MaterialPageRoute(
            builder: (_) => ClothingMetadataReviewScreen(
              imagePath: path,
              suggestion: suggestion,
              analysisStatus: analysisStatus,
              developmentStub: widget.analysisService.isDevelopmentStub,
              editingExistingItem: widget.item != null,
              currentCategory: _category,
              currentSubcategory: _subcategory.text,
              currentColor: _color.text,
              currentStyle: _style.text,
              currentSeason: _season,
            ),
          ),
        );
    if (!mounted || confirmed == null) return false;
    setState(() {
      _updateCategory(confirmed.category);
      _image = path;
      _imageQualityWarnings = qualityWarnings;
      _subcategory.text = confirmed.subcategory ?? '';
      _color.text = confirmed.color;
      _style.text = confirmed.style ?? '';
      _season = confirmed.season;
    });
    return true;
  }

  Future<_AnalysisFailureChoice?> _showAnalysisFailure(AiFailureKind kind) =>
      showDialog<_AnalysisFailureChoice>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Clothing analysis unavailable'),
          content: Text(switch (kind) {
            AiFailureKind.authentication => 'The analysis service denied access. Check its configuration or enter details manually.',
            AiFailureKind.quota => 'The analysis service is rate limited. Try again later or enter details manually.',
            AiFailureKind.timeout =>
              'Analysis timed out. Try again or enter details manually.',
            AiFailureKind.network => 'Could not connect to the analysis service. Check your connection or enter details manually.',
            AiFailureKind.invalidResponse || AiFailureKind.invalidMetadata => 'The analysis result was incomplete. Try again or enter details manually.',
            AiFailureKind.server => 'The analysis service is unavailable. Try again or enter details manually.',
          }),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, _AnalysisFailureChoice.manual),
              child: const Text('Enter Details Manually'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, _AnalysisFailureChoice.retry),
              child: const Text('Try Again'),
            ),
          ],
        ),
      );

  Future<bool?> _showPhotoUploadConsent() => showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: const Text('Upload photo for analysis?'),
      content: const Text(
        'If you allow it, this clothing photo will be sent to the Wardrobe+ demo service and Google Gemini for one-time metadata analysis. The Wardrobe+ Worker does not store the photo. You can continue with manual entry instead.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Use manual entry'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Allow upload'),
        ),
      ],
    ),
  );

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repository = widget.repository;
      final existing = widget.item;
      final name = _name.text.trim().isNotEmpty
          ? _name.text.trim()
          : existing?.name ??
                generatedClothingName(
                  color: _color.text,
                  category: _category!,
                  subcategory: _subcategory.text,
                );
      final category = _category!;
      final color = _color.text.trim();
      final season = _season!;
      final size = _size.text;
      final subcategory = _subcategory.text;
      final style = _style.text;
      final imageReference = _image;

      final ClothingItem saved;
      if (existing == null) {
        saved = await repository.create(
          name: name,
          category: category,
          color: color,
          season: season,
          size: size,
          subcategory: subcategory,
          style: style,
          imageReference: imageReference,
        );
      } else {
        await repository.update(
          ClothingItem(
            id: existing.id,
            name: name,
            category: category,
            color: color,
            season: season,
            size: size,
            subcategory: subcategory,
            style: style,
            imageReference: imageReference,
          ),
        );
        saved =
            await repository.getById(existing.id) ??
            (throw StateError('Updated clothing item not found.'));
      }
      if (mounted) Navigator.of(context).pop(saved);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save this item. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _saving || _picking || _analyzing;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.item == null ? 'Add clothing' : 'Edit clothing'),
        ),
        resizeToAvoidBottomInset: true,
        bottomNavigationBar: _analyzing
            ? SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: const Text('Analyzing your clothing...'),
                      ),
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                      if (_analysisTakingLong) ...[
                        const SizedBox(height: 8),
                        const Text('This is taking longer than usual.'),
                      ],
                    ],
                  ),
                ),
              )
            : null,
        body: Form(
          key: _formKey,
          child: ClothingPageLayout(
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClothingImage.preview(
                  reference: _image,
                  label: 'Clothing photo preview',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () => _pickAndReviewPhoto(
                              widget.takePhoto,
                              fromCamera: true,
                            ),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: const Text('Take photo'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () => _pickAndReviewPhoto(
                              widget.pickImage,
                              fromCamera: false,
                            ),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Choose gallery image'),
                    ),
                  ],
                ),
                if (_image != null)
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            _image = null;
                            _imageQualityWarnings = const [];
                          }),
                    child: const Text('Remove image'),
                  ),
                if (_imageQualityWarnings.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    key: const ValueKey('photo-quality-warning'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.tertiaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Photo quality warning',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        for (final issue in _imageQualityWarnings)
                          Text('• ${issue.message}'),
                        const SizedBox(height: 4),
                        const Text(
                          'You chose to use this photo anyway. You can replace or retake it at any time.',
                        ),
                      ],
                    ),
                  ),
                ],
                const Text('Photo optional. A plain background works best.'),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _name,
                  textInputAction: TextInputAction.next,
                  enabled: !busy,
                  maxLength: ClothingMetadataRules.maxNameLength,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    helperText: 'Optional; generated from confirmed metadata.',
                  ),
                  textCapitalization: TextCapitalization.sentences,
                ),
                const SizedBox(height: 16),
                clothingDropdown<ClothingCategory>(
                  label: 'Category',
                  value: _category,
                  options: ClothingCategory.values,
                  optionLabel: (category) => category.label,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _updateCategory(value)),
                  requiredMessage: 'Choose a category.',
                ),
                const SizedBox(height: 16),
                clothingOptionalTextField(
                  controller: _subcategory,
                  label: 'Subcategory',
                  hint: 'For example, T-shirt or chinos',
                  enabled: !busy,
                  capitalization: TextCapitalization.words,
                ),
                const SizedBox(height: 16),
                clothingOptionalTextField(
                  controller: _style,
                  label: 'Style',
                  hint: 'For example, Casual or Business',
                  enabled: !busy,
                  capitalization: TextCapitalization.words,
                ),
                const SizedBox(height: 16),
                _buildSizeField(busy),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _color,
                  textInputAction: TextInputAction.next,
                  enabled: !busy,
                  maxLength: ClothingMetadataRules.maxColorLength,
                  decoration: const InputDecoration(labelText: 'Color'),
                  textCapitalization: TextCapitalization.words,
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a color.'
                      : null,
                ),
                const SizedBox(height: 16),
                clothingDropdown<ClothingSeason>(
                  label: 'Season',
                  value: _season,
                  options: ClothingSeason.values,
                  optionLabel: (season) => season.label,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _season = value),
                  requiredMessage: 'Choose a season.',
                ),
              ],
            ),
            actions: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton(
                  onPressed: busy ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save clothing'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
