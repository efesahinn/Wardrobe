import 'package:flutter/material.dart';

import '../../../../core/widgets/empty_state.dart';
import '../../../outfit_recommendations/domain/outfit_engine.dart';
import '../../../outfit_recommendations/domain/outfit_journal.dart';
import '../../../outfit_recommendations/presentation/widgets/saved_outfit_widgets.dart';
import '../../../wardrobe/domain/clothing_item.dart';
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
  late Future<(List<OutfitEntry>, Map<String, ClothingItem>)> _data = _load();

  Future<(List<OutfitEntry>, Map<String, ClothingItem>)> _load() async => (
    await widget.journal.favorites(),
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
        ),
      ),
    );
  }

  Future<void> _remove(int id) async {
    try {
      await widget.journal.removeFavorite(id);
      if (mounted) {
        setState(() {
          _data = _load();
        });
      }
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
      child: FutureBuilder<(List<OutfitEntry>, Map<String, ClothingItem>)>(
        future: _data,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return Center(
              child: snapshot.hasError
                  ? const Text('Could not load favorites.')
                  : const CircularProgressIndicator(),
            );
          }
          final (entries, owned) = snapshot.data!;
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
                    SavedOutfitCard(
                      entry: entry,
                      owned: owned,
                      showOccasion: false,
                      onTap: () => _showDetails(entry, owned),
                      trailing: IconButton(
                        tooltip: 'Remove favorite',
                        icon: const Icon(Icons.favorite),
                        onPressed: () => _remove(entry.id),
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
