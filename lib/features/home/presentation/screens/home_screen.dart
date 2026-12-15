import 'package:flutter/material.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/widgets/empty_state.dart';
import '../../../calendar/domain/calendar_state.dart';
import '../../../calendar/presentation/widgets/today_schedule_card.dart';
import '../../../wardrobe/domain/clothing_item.dart';
import '../../../wardrobe/presentation/widgets/clothing_image.dart';
import '../../../weather/domain/weather_state.dart';
import '../../../weather/presentation/widgets/weather_card.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.items,
    required this.onAddClothing,
    required this.onViewAll,
    required this.onOpenClothing,
    required this.onRetry,
    required this.weatherState,
    required this.calendarState,
  });

  final Future<List<ClothingItem>> items;
  final VoidCallback onAddClothing;
  final VoidCallback onViewAll;
  final ValueChanged<ClothingItem> onOpenClothing;
  final VoidCallback onRetry;
  final WeatherState weatherState;
  final CalendarState calendarState;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      key: const PageStorageKey('home-scroll'),
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Semantics(
                    header: true,
                    child: Text(appName, style: theme.textTheme.headlineMedium),
                  ),
                  Text(
                    'Your wardrobe starts here',
                    style: theme.textTheme.bodyLarge,
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: onAddClothing,
                    icon: const Icon(Icons.add),
                    label: const Text('Add clothing'),
                  ),
                  OutlinedButton(
                    onPressed: onViewAll,
                    child: const Text('View all'),
                  ),
                ],
              ),
              WeatherCard(state: weatherState),
              TodayScheduleCard(state: calendarState),
              FutureBuilder(
                future: items,
                builder: (context, snapshot) {
                  if (snapshot.data case final clothing?) {
                    return _buildOverview(context, clothing);
                  }
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: CircularProgressIndicator(
                          semanticsLabel: 'Loading wardrobe',
                        ),
                      ),
                    );
                  }
                  return EmptyState(
                    icon: Icons.error_outline,
                    title: 'Could not load your wardrobe.',
                    message: 'Please try again.',
                    actions: [
                      OutlinedButton(
                        onPressed: onRetry,
                        child: const Text('Retry'),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOverview(BuildContext context, List<ClothingItem> clothing) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final counts = <ClothingCategory, int>{};
    for (final item in clothing) {
      counts.update(item.category, (count) => count + 1, ifAbsent: () => 1);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Card.filled(
          margin: EdgeInsets.zero,
          color: colors.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  'Total clothing items',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
                Text(
                  '${clothing.length}',
                  style: theme.textTheme.displaySmall?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (clothing.isEmpty)
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text('Your wardrobe is empty'),
              Text('Add your first clothing item to get started.'),
            ],
          ),
        _sectionHeading(context, 'Categories'),
        _categoryCards(context, counts),
        if (clothing.isNotEmpty) ...[
          _sectionHeading(context, 'Recently added'),
          for (final item in clothing.reversed.take(4))
            _recentClothingCard(context, item),
        ],
      ],
    );
  }

  Widget _sectionHeading(BuildContext context, String title) => Semantics(
    header: true,
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );

  Widget _categoryCards(
    BuildContext context,
    Map<ClothingCategory, int> counts,
  ) {
    final theme = Theme.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);
    const gap = 8.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = ((constraints.maxWidth + gap) / (136 * textScale + gap))
            .floor()
            .clamp(1, 3);
        final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final category in ClothingCategory.values)
              SizedBox(
                width: width,
                child: Card.filled(
                  key: ValueKey(category),
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(category.label),
                        Text(
                          '${counts[category] ?? 0}',
                          style: theme.textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _recentClothingCard(BuildContext context, ClothingItem item) => Card(
    key: ValueKey(item.id),
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => onOpenClothing(item),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          spacing: 12,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox.square(
                dimension: 64,
                child: ClothingImage(
                  reference: item.imageReference,
                  label: 'Photo of ${item.name}',
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    item.name,
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(item.category.label),
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    ),
  );
}
