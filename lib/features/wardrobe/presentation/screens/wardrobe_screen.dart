import 'package:flutter/material.dart';

import '../../../../core/widgets/empty_state.dart';
import '../../data/local_image_quality_service.dart';
import '../../domain/clothing_analysis_service.dart';
import '../../domain/clothing_item.dart';
import '../../domain/wardrobe_repository.dart';
import '../gallery_image_picker.dart';
import '../widgets/clothing_image.dart';
import 'clothing_detail_screen.dart';
import 'clothing_form_screen.dart';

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
  });
  final WardrobeRepository repository;
  final Future<List<ClothingItem>>? items;
  final VoidCallback? onRefresh;
  final PickClothingImage pickImage;
  final PickClothingImage retrieveLostPhoto;
  final VoidCallback? onPhotoRecovered;
  final CheckClothingImageQuality checkImageQuality;
  final ClothingAnalysisService analysisService;

  @override
  State<WardrobeScreen> createState() => _WardrobeScreenState();
}

class _WardrobeScreenState extends State<WardrobeScreen> {
  Future<List<ClothingItem>>? _localItems;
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
    final visible = filterClothingItems(items, _category);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final columns = (constraints.maxWidth / (200 * scale.clamp(1, 2)))
            .floor()
            .clamp(1, 4);
        return CustomScrollView(
          key: const PageStorageKey('wardrobe-scroll'),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        'Your digital wardrobe',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Your clothing is stored locally on this device.',
                    ),
                    if (_recoveredPhotoPath case final path?) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'A photo from your last session was recovered. '
                        'You can review it and add it as a new item.',
                      ),
                      OutlinedButton(
                        onPressed: () => _open(null, recoveredPhotoPath: path),
                        child: const Text('Review recovered photo'),
                      ),
                    ],
                    if (_photoRecoveryFailed) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Could not recover the previous photo. Choose it again.',
                      ),
                    ],
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => _open(null),
                      icon: const Icon(Icons.add),
                      label: const Text('Add clothing'),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<ClothingCategory>(
                      initialValue: _category,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Filter by category',
                      ),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('All')),
                        for (final category in ClothingCategory.values)
                          DropdownMenuItem(
                            value: category,
                            child: Text(category.label),
                          ),
                      ],
                      onChanged: (value) => setState(() => _category = value),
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
                      : 'Choose All or add clothing in this category.',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    mainAxisExtent: 180 + 100 * scale,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final item = visible[index];
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _open(item),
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
}
