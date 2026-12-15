import 'package:flutter/material.dart';

import '../../../wardrobe/domain/clothing_item.dart';
import '../../../wardrobe/presentation/widgets/clothing_image.dart';
import '../../domain/outfit_journal.dart';
import '../../domain/outfit_engine.dart';

class SavedOutfitCard extends StatelessWidget {
  const SavedOutfitCard({
    super.key,
    required this.entry,
    required this.owned,
    required this.onTap,
    this.trailing,
    this.showOccasion = true,
  });

  final OutfitEntry entry;
  final Map<String, ClothingItem> owned;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool showOccasion;

  @override
  Widget build(BuildContext context) => Card.outlined(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    showOccasion ? entry.occasion.label : 'Saved outfit',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                ?trailing,
                const Icon(Icons.chevron_right),
              ],
            ),
            Text(
              MaterialLocalizations.of(context)
                  .formatMediumDate(entry.createdAt.toLocal()),
            ),
            SizedBox(
              height: 58,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: entry.pieces.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final piece = entry.pieces[index];
                  return SizedBox.square(
                    dimension: 58,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: ClothingImage(
                        reference: owned[piece.id]?.imageReference,
                        label: 'Photo of ${piece.name}',
                      ),
                    ),
                  );
                },
              ),
            ),
            Text(
              entry.pieces
                  .map(
                    (piece) => owned.containsKey(piece.id)
                        ? piece.name
                        : '${piece.name} (removed)',
                  )
                  .join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    ),
  );
}

class SavedOutfitDetails extends StatelessWidget {
  const SavedOutfitDetails({
    super.key,
    required this.entry,
    required this.owned,
    required this.onReuse,
    this.onDelete,
  });

  final OutfitEntry entry;
  final Map<String, ClothingItem> owned;
  final VoidCallback onReuse;
  final Future<void> Function()? onDelete;

  @override
  Widget build(BuildContext context) {
    final complete =
        entry.pieces.every((piece) => owned.containsKey(piece.id)) &&
        isCompleteOutfit([for (final piece in entry.pieces) ?owned[piece.id]]);
    return Scaffold(
      appBar: AppBar(title: const Text('Outfit Details')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              entry.occasion.label,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              MaterialLocalizations.of(context)
                  .formatMediumDate(entry.createdAt.toLocal()),
            ),
            const SizedBox(height: 16),
            for (final piece in entry.pieces)
              Card.outlined(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 88,
                        child: ClothingImage(
                          reference: owned[piece.id]?.imageReference,
                          label: 'Photo of ${piece.name}',
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          owned.containsKey(piece.id)
                              ? piece.name
                              : '${piece.name} (removed)',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (!complete)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'This outfit cannot be reused because a garment was removed.',
                ),
              ),
            FilledButton.icon(
              onPressed: complete ? onReuse : null,
              icon: const Icon(Icons.checkroom),
              label: const Text('Use Outfit'),
            ),
            if (onDelete != null)
              TextButton.icon(
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Delete wear record?'),
                      content: const Text(
                        'This will update your wardrobe usage statistics.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dialogContext, true),
                          child: const Text('Delete'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true && context.mounted) await onDelete!();
                },
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete wear record'),
              ),
          ],
        ),
      ),
    );
  }
}
