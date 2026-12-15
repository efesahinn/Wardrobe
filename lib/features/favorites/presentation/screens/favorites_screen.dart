import 'package:flutter/material.dart';

import '../../../../core/widgets/empty_state.dart';
import '../../../outfit_recommendations/domain/outfit_engine.dart';
import '../../../outfit_recommendations/domain/outfit_journal.dart';
import '../../../wardrobe/domain/wardrobe_repository.dart';

class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({
    super.key,
    required this.journal,
    required this.wardrobe,
  });
  final OutfitJournal journal;
  final WardrobeRepository wardrobe;

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  late Future<(List<OutfitEntry>, Set<String>)> _data = _load();

  Future<(List<OutfitEntry>, Set<String>)> _load() async => (
    await widget.journal.favorites(),
    (await widget.wardrobe.getAll()).map((item) => item.id).toSet(),
  );

  Future<void> _remove(int id) async {
    try {
      await widget.journal.removeFavorite(id);
      if (mounted) setState(() => _data = _load());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove favorite.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Favorites')),
    body: SafeArea(
      child: FutureBuilder<(List<OutfitEntry>, Set<String>)>(
        future: _data,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return Center(
              child: snapshot.hasError
                  ? const Text('Could not load favorites.')
                  : const CircularProgressIndicator(),
            );
          }
          final (entries, existing) = snapshot.data!;
          if (entries.isEmpty) {
            return const EmptyState(
              icon: Icons.favorite_outline,
              title: 'Your favorite outfits',
              message: 'Save an outfit from the Outfits tab to see it here.',
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final occasion in OutfitOccasion.values)
                if (entries.any((entry) => entry.occasion == occasion)) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      occasion.label,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  for (final entry in entries.where(
                    (entry) => entry.occasion == occasion,
                  ))
                    Card.outlined(
                      child: ListTile(
                        title: Text(
                          entry.pieces
                              .map(
                                (piece) => existing.contains(piece.id)
                                    ? piece.name
                                    : '${piece.name} (removed)',
                              )
                              .join(' · '),
                        ),
                        subtitle: Text(
                          MaterialLocalizations.of(context)
                              .formatMediumDate(entry.createdAt.toLocal()),
                        ),
                        trailing: IconButton(
                          tooltip: 'Remove favorite',
                          icon: const Icon(Icons.favorite),
                          onPressed: () => _remove(entry.id),
                        ),
                      ),
                    ),
                ],
            ],
          );
        },
      ),
    ),
  );
}
