import 'package:flutter/material.dart';

import '../../domain/clothing_analysis_service.dart';
import '../../domain/clothing_item.dart';
import '../../domain/clothing_metadata.dart';
import '../widgets/clothing_image.dart';
import '../widgets/clothing_page_layout.dart';

enum ClothingAnalysisStatus { suggested, manual, unavailable, failed }

class ConfirmedClothingMetadata {
  const ConfirmedClothingMetadata({
    required this.category,
    required this.color,
    required this.season,
    this.subcategory,
    this.style,
  });

  final ClothingCategory category;
  final String color;
  final ClothingSeason season;
  final String? subcategory;
  final String? style;
}

class ClothingMetadataReviewScreen extends StatefulWidget {
  const ClothingMetadataReviewScreen({
    super.key,
    required this.imagePath,
    required this.analysisStatus,
    required this.developmentStub,
    this.editingExistingItem = false,
    this.suggestion,
    this.currentCategory,
    this.currentSubcategory,
    this.currentColor,
    this.currentStyle,
    this.currentSeason,
  });

  final String imagePath;
  final ClothingAnalysisSuggestion? suggestion;
  final ClothingAnalysisStatus analysisStatus;
  final bool developmentStub;
  final bool editingExistingItem;
  final ClothingCategory? currentCategory;
  final String? currentSubcategory;
  final String? currentColor;
  final String? currentStyle;
  final ClothingSeason? currentSeason;

  @override
  State<ClothingMetadataReviewScreen> createState() =>
      _ClothingMetadataReviewScreenState();
}

class _ClothingMetadataReviewScreenState
    extends State<ClothingMetadataReviewScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _subcategory;
  late final TextEditingController _color;
  late final TextEditingController _style;
  late ClothingCategory? _category;
  late ClothingSeason? _season;

  String? _preferredText(String? current, String? suggested) {
    if (widget.editingExistingItem) return current;
    return ClothingMetadataRules.normalizedOptionalText(current) ?? suggested;
  }

  @override
  void initState() {
    super.initState();
    final suggestion = widget.suggestion;
    _category = widget.currentCategory ?? suggestion?.category;
    _season = widget.currentSeason ?? suggestion?.season;
    _subcategory = TextEditingController(
      text: _preferredText(widget.currentSubcategory, suggestion?.subcategory),
    );
    _color = TextEditingController(
      text: _preferredText(widget.currentColor, suggestion?.color),
    );
    _style = TextEditingController(
      text: _preferredText(widget.currentStyle, suggestion?.style),
    );
  }

  @override
  void dispose() {
    _subcategory.dispose();
    _color.dispose();
    _style.dispose();
    super.dispose();
  }

  void _confirm() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      ConfirmedClothingMetadata(
        category: _category!,
        color: _color.text,
        season: _season!,
        subcategory: _subcategory.text,
        style: _style.text,
      ),
    );
  }

  void _applySuggestion() {
    final suggestion = widget.suggestion;
    if (suggestion == null) return;
    setState(() {
      _category = suggestion.category ?? _category;
      _season = suggestion.season ?? _season;
      _subcategory.text = suggestion.subcategory ?? _subcategory.text;
      _color.text = suggestion.color ?? _color.text;
      _style.text = suggestion.style ?? _style.text;
    });
  }

  @override
  Widget build(BuildContext context) {
    final (message, icon) =
        widget.developmentStub &&
            widget.analysisStatus == ClothingAnalysisStatus.suggested
        ? (
            'Development stub: these are sample test values, not real AI predictions.',
            Icons.science_outlined,
          )
        : switch (widget.analysisStatus) {
            ClothingAnalysisStatus.suggested => (
              'Review and edit every suggested value before confirming.',
              Icons.auto_awesome_outlined,
            ),
            ClothingAnalysisStatus.manual => (
              'Your photo was not uploaded. Enter the metadata manually to continue.',
              Icons.edit_outlined,
            ),
            ClothingAnalysisStatus.unavailable => (
              'Automated analysis is unavailable. Enter the metadata manually to continue.',
              Icons.info_outline,
            ),
            ClothingAnalysisStatus.failed => (
              'We could not analyze this photo. Enter the metadata manually to continue.',
              Icons.info_outline,
            ),
          };
    return Scaffold(
      appBar: AppBar(title: const Text('Review clothing metadata')),
      body: Form(
        key: _formKey,
        child: ClothingPageLayout(
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              ClothingImage.preview(
                reference: widget.imagePath,
                label: 'Selected clothing photo',
              ),
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon),
                    const SizedBox(width: 8),
                    Expanded(child: Text(message)),
                  ],
                ),
              ),
              if (widget.editingExistingItem && widget.suggestion != null)
                OutlinedButton.icon(
                  onPressed: _applySuggestion,
                  icon: const Icon(Icons.auto_fix_high_outlined),
                  label: const Text('Apply AI suggestions'),
                ),
              clothingDropdown<ClothingCategory>(
                key: ValueKey('review-category-${_category?.name}'),
                label: 'Category',
                value: _category,
                options: ClothingCategory.values,
                optionLabel: (category) => category.label,
                onChanged: (value) => setState(() => _category = value),
                requiredMessage: 'Choose a category.',
              ),
              clothingOptionalTextField(
                controller: _subcategory,
                label: 'Subcategory',
              ),
              TextFormField(
                controller: _color,
                maxLength: ClothingMetadataRules.maxColorLength,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Color'),
                validator: (value) {
                  final color = value?.trim() ?? '';
                  if (color.isEmpty) return 'Enter a color.';
                  if (color.length > ClothingMetadataRules.maxColorLength) {
                    return 'Color must be ${ClothingMetadataRules.maxColorLength} characters or fewer.';
                  }
                  return null;
                },
              ),
              clothingOptionalTextField(controller: _style, label: 'Style'),
              clothingDropdown<ClothingSeason>(
                key: ValueKey('review-season-${_season?.name}'),
                label: 'Season',
                value: _season,
                options: ClothingSeason.values,
                optionLabel: (season) => season.label,
                onChanged: (value) => setState(() => _season = value),
                requiredMessage: 'Choose a season.',
              ),
              const Text(
                'Size is never inferred from a photo. Enter it manually on the clothing form.',
              ),
            ],
          ),
          actions: FilledButton.icon(
            onPressed: _confirm,
            icon: const Icon(Icons.check),
            label: const Text('Confirm metadata'),
          ),
        ),
      ),
    );
  }
}
