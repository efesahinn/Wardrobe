import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/empty_state.dart';
import '../../data/local_image_quality_service.dart';
import '../../domain/clothing_analysis_service.dart';
import '../../domain/clothing_item.dart';
import '../../domain/wardrobe_repository.dart';
import '../gallery_image_picker.dart';
import '../widgets/clothing_image.dart';
import 'clothing_detail_screen.dart';
import 'clothing_form_screen.dart';

enum _WardrobeView { recent, all, category }

class WardrobeScreen extends StatefulWidget {
  const WardrobeScreen({
    super.key,
    required this.repository,
    this.items,
    this.onRefresh,
    this.pickImage = pickGalleryImage,
    this.retrieveLostPhoto = retrieveLostClothingPhoto,
    this.onPhotoRecovered,
    this.checkImageQuality = checkLocalImageQuality,
    this.analysisService = const UnavailableClothingAnalysisService(),
    this.readOnlyTestMode = false,
  });

  final WardrobeRepository repository;
  final Future<List<ClothingItem>>? items;
  final VoidCallback? onRefresh;
  final PickClothingImage pickImage;
  final PickClothingImage retrieveLostPhoto;
  final VoidCallback? onPhotoRecovered;
  final CheckClothingImageQuality checkImageQuality;
  final ClothingAnalysisService analysisService;
  final bool readOnlyTestMode;

  @override
  State<WardrobeScreen> createState() => _WardrobeScreenState();
}

class _WardrobeScreenState extends State<WardrobeScreen> {
  Future<List<ClothingItem>>? _localItems;
  _WardrobeView _view = _WardrobeView.recent;
  ClothingCategory? _category;
  String? _recoveredPhotoPath;
  bool _photoRecoveryFailed = false;

  @override
  void initState() {
    super.initState();
    _recoverPhoto();
  }

  Future<void> _recoverPhoto() async {
    final String? path;
    try {
      path = await widget.retrieveLostPhoto();
    } catch (_) {
      if (mounted) setState(() => _photoRecoveryFailed = true);
      return;
    }
    if (!mounted || path == null) return;
    setState(() => _recoveredPhotoPath = path);
    widget.onPhotoRecovered?.call();
  }

  void _refresh() {
    final refresh = widget.onRefresh;
    if (refresh != null) {
      refresh();
    } else {
      setState(() => _localItems = null);
    }
  }

  Future<void> _open(ClothingItem? item, {String? recoveredPhotoPath}) async {
    final saved = await Navigator.of(context).push(
      MaterialPageRoute<ClothingItem>(
        builder: (_) => item == null
            ? ClothingFormScreen(
                repository: widget.repository,
                recoveredPhotoPath: recoveredPhotoPath,
                pickImage: widget.pickImage,
                checkImageQuality: widget.checkImageQuality,
                analysisService: widget.analysisService,
              )
            : ClothingDetailScreen(
                item: item,
                repository: widget.repository,
                pickImage: widget.pickImage,
                checkImageQuality: widget.checkImageQuality,
                analysisService: widget.analysisService,
              ),
      ),
    );
    if (!mounted) return;
    if (recoveredPhotoPath != null && saved != null) {
      setState(() => _recoveredPhotoPath = null);
    }
    _refresh();
  }

  List<ClothingItem> _visibleItems(List<ClothingItem> items) => switch (_view) {
    _WardrobeView.recent => items.reversed.take(4).toList(),
    _WardrobeView.all => items,
    _WardrobeView.category => filterClothingItems(items, _category),
  };

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future:
        widget.items ?? (_localItems ??= Future.sync(widget.repository.getAll)),
    builder: _buildWardrobe,
  );

  Widget _buildWardrobe(
    BuildContext context,
    AsyncSnapshot<List<ClothingItem>> snapshot,
  ) {
    final items = snapshot.data ?? const <ClothingItem>[];
    final visible = _visibleItems(items);
    final counts = <ClothingCategory, int>{};
    for (final item in items) {
      counts.update(item.category, (count) => count + 1, ifAbsent: () => 1);
    }
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontal =
            ((constraints.maxWidth - 800) / 2)
                .clamp(0, double.infinity)
                .toDouble() +
            16;
        final columns = scale >= 2.5 ? 1 : 2;
        return CustomScrollView(
          key: const PageStorageKey('wardrobe-scroll'),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            widget.readOnlyTestMode
                                ? "Women's Demo Wardrobe"
                                : 'My Wardrobe',
                            style: Theme.of(context).textTheme.headlineMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: appInk,
                                ),
                          ),
                        ),
                        if (!widget.readOnlyTestMode)
                          FilledButton.icon(
                            onPressed: () => _open(null),
                            icon: const Icon(Icons.add),
                            label: const Text('Add clothing'),
                          ),
                      ],
                    ),
                    Text(
                      '${items.length} items',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (_recoveredPhotoPath case final path?) ...[
                      if (!widget.readOnlyTestMode) ...[
                        const Text(
                          'A photo from your last session was recovered. You can review it and add it as a new item.',
                        ),
                        OutlinedButton(
                          onPressed: () =>
                              _open(null, recoveredPhotoPath: path),
                          child: const Text('Review recovered photo'),
                        ),
                      ],
                    ],
                    if (_photoRecoveryFailed)
                      const Text(
                        'Could not recover the previous photo. Choose it again.',
                      ),
                    Text(
                      'Categories',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    LayoutBuilder(
                      builder: (context, width) {
                        const gap = 8.0;
                        final count =
                            ((width.maxWidth + gap) /
                                    (130 * scale.clamp(1, 2) + gap))
                                .floor()
                                .clamp(1, 3);
                        final cardWidth =
                            (width.maxWidth - (count - 1) * gap) / count;
                        return Wrap(
                          spacing: gap,
                          runSpacing: gap,
                          children: [
                            for (final category in ClothingCategory.values)
                              SizedBox(
                                width: cardWidth,
                                child: Card.filled(
                                  key: ValueKey(category),
                                  margin: EdgeInsets.zero,
                                  color:
                                      _view == _WardrobeView.category &&
                                          _category == category
                                      ? appSelected
                                      : _categoryColor(category),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    side:
                                        _view == _WardrobeView.category &&
                                            _category == category
                                        ? const BorderSide(
                                            color: appInk,
                                            width: 2,
                                          )
                                        : const BorderSide(color: appBorder),
                                  ),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: () => setState(() {
                                      _view = _WardrobeView.category;
                                      _category = category;
                                    }),
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        spacing: 6,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  category.label,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    color: appInk,
                                                  ),
                                                ),
                                              ),
                                              Icon(
                                                _categoryIcon(category),
                                                size: 17,
                                                color: appMuted,
                                              ),
                                            ],
                                          ),
                                          Text(
                                            '${counts[category] ?? 0}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .headlineSmall
                                                ?.copyWith(
                                                  color: appInk,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Recently Added'),
                          labelStyle: const TextStyle(
                            color: appInk,
                            fontWeight: FontWeight.w600,
                          ),
                          selectedColor: appSelected,
                          backgroundColor: appCard,
                          selected: _view == _WardrobeView.recent,
                          onSelected: (_) => setState(() {
                            _view = _WardrobeView.recent;
                            _category = null;
                          }),
                        ),
                        ChoiceChip(
                          label: const Text('All Items'),
                          labelStyle: const TextStyle(
                            color: appInk,
                            fontWeight: FontWeight.w600,
                          ),
                          selectedColor: appSelected,
                          backgroundColor: appCard,
                          selected: _view == _WardrobeView.all,
                          onSelected: (_) => setState(() {
                            _view = _WardrobeView.all;
                            _category = null;
                          }),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (!snapshot.hasData &&
                snapshot.connectionState != ConnectionState.done)
              const SliverToBoxAdapter(
                child: Center(child: CircularProgressIndicator()),
              )
            else if (snapshot.hasError)
              SliverToBoxAdapter(
                child: EmptyState(
                  icon: Icons.error_outline,
                  title: 'Could not load your wardrobe.',
                  message: 'Please try again.',
                  actions: [
                    OutlinedButton(
                      onPressed: _refresh,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else if (visible.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(
                  icon: Icons.checkroom_outlined,
                  title: items.isEmpty
                      ? 'Your wardrobe is empty'
                      : 'No matching clothing',
                  message: items.isEmpty
                      ? 'Add your first clothing item to get started.'
                      : 'Choose All Items or another category.',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 24),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    mainAxisExtent: scale >= 2.5 ? 390 : 235 + 50 * scale,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final item = visible[index];
                    return Card(
                      key: ValueKey(item.id),
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: widget.readOnlyTestMode
                            ? null
                            : () => _open(item),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: ClothingImage(
                                reference: item.imageReference,
                                label: 'Photo of ${item.name}',
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  Text(item.category.label),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }, childCount: visible.length),
                ),
              ),
          ],
        );
      },
    );
  }

  Color _categoryColor(ClothingCategory category) => switch (category) {
    ClothingCategory.tops => const Color(0xFFF4EFE7),
    ClothingCategory.bottoms => const Color(0xFFEEECE8),
    ClothingCategory.dresses => const Color(0xFFF5ECEB),
    ClothingCategory.outerwear => const Color(0xFFEFE8DE),
    ClothingCategory.shoes => const Color(0xFFF0F1F0),
    ClothingCategory.accessories => const Color(0xFFECE7E2),
  };

  IconData _categoryIcon(ClothingCategory category) => switch (category) {
    ClothingCategory.tops => Icons.checkroom_outlined,
    ClothingCategory.bottoms => Icons.straighten_outlined,
    ClothingCategory.dresses => Icons.dry_cleaning_outlined,
    ClothingCategory.outerwear => Icons.layers_outlined,
    ClothingCategory.shoes => Icons.hiking_outlined,
    ClothingCategory.accessories => Icons.watch_outlined,
  };
}
