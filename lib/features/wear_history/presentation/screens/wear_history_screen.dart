import 'package:flutter/material.dart';

import '../../../../core/widgets/empty_state.dart';
import '../../../outfit_recommendations/domain/outfit_journal.dart';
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
  late final Future<(List<OutfitEntry>, Set<String>)> _data = _load();

  Future<(List<OutfitEntry>, Set<String>)> _load() async => (
    await widget.journal.history(),
    (await widget.wardrobe.getAll()).map((item) => item.id).toSet(),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Wear History')),
    body: SafeArea(
      child: FutureBuilder<(List<OutfitEntry>, Set<String>)>(
        future: _data,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return Center(
              child: snapshot.hasError
                  ? const Text('Could not load Wear History.')
                  : const CircularProgressIndicator(),
            );
          }
          final (entries, existing) = snapshot.data!;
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
              Card.outlined(
                child: ListTile(
                  title: Text(entry.occasion.label),
                  subtitle: Text(
                    entry.pieces
                        .map(
                          (piece) => existing.contains(piece.id)
                              ? piece.name
                              : '${piece.name} (removed)',
                        )
                        .join(' · '),
                  ),
                ),
              ),
            );
          }
          return ListView(padding: const EdgeInsets.all(16), children: cards);
        },
      ),
    ),
  );
}
