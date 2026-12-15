import 'package:flutter/material.dart';

import '../../../../core/widgets/empty_state.dart';
import '../../../outfit_recommendations/domain/outfit_journal.dart';
import '../../../outfit_recommendations/presentation/widgets/saved_outfit_widgets.dart';
import '../../../wardrobe/domain/clothing_item.dart';
import '../../../wardrobe/domain/wardrobe_repository.dart';

class WearHistoryScreen extends StatefulWidget {
  const WearHistoryScreen({
    super.key,
    required this.journal,
    required this.wardrobe,
  });
  final OutfitJournal journal;
  final WardrobeRepository wardrobe;

  @override
  State<WearHistoryScreen> createState() => _WearHistoryScreenState();
}

class _WearHistoryScreenState extends State<WearHistoryScreen> {
  late Future<(List<OutfitEntry>, Map<String, ClothingItem>)> _data = _load();

  Future<(List<OutfitEntry>, Map<String, ClothingItem>)> _load() async => (
    await widget.journal.history(),
    {for (final item in await widget.wardrobe.getAll()) item.id: item},
  );

  void _showDetails(OutfitEntry entry, Map<String, ClothingItem> owned) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (detailContext) => SavedOutfitDetails(
          entry: entry,
          owned: owned,
          onReuse: () {
            Navigator.pop(detailContext);
            Navigator.pop(context, entry);
          },
          onDelete: () async {
            try {
              await widget.journal.removeWear(entry.id);
              if (!mounted) return;
            setState(() {
              _data = _load();
            });
              if (detailContext.mounted) Navigator.pop(detailContext);
            } catch (_) {
              if (detailContext.mounted) {
                ScaffoldMessenger.of(detailContext).showSnackBar(
                  const SnackBar(
                    content: Text('Could not delete wear record.'),
                  ),
                );
              }
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Wear History')),
    body: SafeArea(
      child: FutureBuilder<(List<OutfitEntry>, Map<String, ClothingItem>)>(
        future: _data,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return Center(
              child: snapshot.hasError
                  ? const Text('Could not load Wear History.')
                  : const CircularProgressIndicator(),
            );
          }
          final (entries, owned) = snapshot.data!;
          if (entries.isEmpty) {
            return const EmptyState(
              icon: Icons.history,
              title: 'What you wore',
              message: 'Tap I Wore This on an outfit to record it.',
            );
          }
          String? previousDay;
          final cards = <Widget>[];
          for (final entry in entries) {
            final day = DateUtils.dateOnly(entry.createdAt.toLocal())
                .toIso8601String();
            if (day != previousDay) {
              previousDay = day;
              cards.add(
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    MaterialLocalizations.of(context)
                        .formatMediumDate(entry.createdAt.toLocal()),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              );
            }
            cards.add(
              SavedOutfitCard(
                entry: entry,
                owned: owned,
                onTap: () => _showDetails(entry, owned),
              ),
            );
          }
          return ListView(padding: const EdgeInsets.all(16), children: cards);
        },
      ),
    ),
  );
}
