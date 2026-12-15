import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../outfit_recommendations/domain/outfit_journal.dart';
import '../../../wardrobe/domain/clothing_item.dart';
import '../../../wardrobe/presentation/widgets/clothing_image.dart';

class WardrobeInsightsCard extends StatefulWidget {
  const WardrobeInsightsCard({
    super.key,
    required this.items,
    required this.history,
    this.now,
  });

  final List<ClothingItem> items;
  final List<OutfitEntry> history;
  final DateTime? now;

  @override
  State<WardrobeInsightsCard> createState() => _WardrobeInsightsCardState();
}

class _WardrobeInsightsCardState extends State<WardrobeInsightsCard> {
  bool _weekly = true;

  @override
  Widget build(BuildContext context) {
    final usage = calculateUsage(
      widget.history,
      widget.items.map((item) => item.id),
      widget.now ?? DateTime.now(),
    );
    final counts = _weekly ? usage.week : usage.month;
    final total = _weekly ? usage.weekTotal : usage.monthTotal;
    final usedCount = widget.items
        .where((item) => (counts[item.id] ?? 0) > 0)
        .length;
    final utilization = widget.items.isEmpty
        ? 0
        : (100 * usedCount / widget.items.length).round();
    final everWorn = widget.history
        .expand((entry) => entry.pieces.map((piece) => piece.id))
        .toSet();
    final highest = counts.values.fold<int>(
      0,
      (max, count) => count > max ? count : max,
    );
    final sorted = [...widget.items]
      ..sort((a, b) {
        final difference = (counts[b.id] ?? 0).compareTo(counts[a.id] ?? 0);
        return difference != 0 ? difference : a.name.compareTo(b.name);
      });
    final period = _weekly ? 'this week' : 'this month';

    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(
              'Wardrobe Insights',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Weekly'),
                  selected: _weekly,
                  onSelected: (_) => setState(() => _weekly = true),
                ),
                ChoiceChip(
                  label: const Text('Monthly'),
                  selected: !_weekly,
                  onSelected: (_) => setState(() => _weekly = false),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _metric(context, '$total', 'Garment wears'),
                _metric(context, '$utilization%', 'Wardrobe utilization'),
              ],
            ),
            Text('$usedCount of ${widget.items.length} garments worn $period'),
            if (widget.items.isEmpty)
              const Text('Add clothing to see usage insights.'),
            for (final item in sorted)
              _garmentRow(
                context,
                item,
                counts[item.id] ?? 0,
                highest,
                everWorn.contains(item.id),
              ),
          ],
        ),
      ),
    );
  }

  Widget _metric(BuildContext context, String value, String label) => Container(
    width: 150,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: appSage,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontWeight: FontWeight.bold, color: appPrimary),
        ),
        Text(label),
      ],
    ),
  );

  Widget _garmentRow(
    BuildContext context,
    ClothingItem item,
    int count,
    int highest,
    bool everWorn,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      SizedBox.square(
        dimension: 52,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ClothingImage(
            reference: item.imageReference,
            label: 'Photo of ${item.name}',
          ),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (!everWorn)
              Text(
                'Never worn',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (count > 0 && count == highest)
              const Text('Most worn', style: TextStyle(color: appPrimary)),
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: highest == 0 ? 0 : count / highest,
              minHeight: 6,
              color: appPrimary,
              backgroundColor: appSage,
              borderRadius: BorderRadius.circular(6),
              semanticsLabel: '${item.name}: $count wears',
            ),
          ],
        ),
      ),
      const SizedBox(width: 8),
      Text('$count×'),
    ],
  );
}
