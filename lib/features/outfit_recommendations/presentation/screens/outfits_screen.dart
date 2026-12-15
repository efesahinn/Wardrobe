import 'package:flutter/material.dart';

import '../../../../core/routing/route_paths.dart';
import '../../../wardrobe/domain/clothing_item.dart';
import '../../../wardrobe/presentation/widgets/clothing_image.dart';
import '../../../weather/domain/weather_state.dart';
import '../../domain/outfit_engine.dart';

class OutfitsScreen extends StatefulWidget {
  const OutfitsScreen({
    super.key,
    required this.items,
    required this.weatherState,
    this.generationRequest = 0,
  });

  final Future<List<ClothingItem>> items;
  final WeatherState weatherState;
  final int generationRequest;

  @override
  State<OutfitsScreen> createState() => _OutfitsScreenState();
}

class _OutfitsScreenState extends State<OutfitsScreen> {
  OutfitOccasion _occasion = OutfitOccasion.casual;
  List<OutfitRecommendation>? _recommendations;
  bool _loading = false;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    if (widget.generationRequest > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _generate();
      });
    }
  }

  @override
  void didUpdateWidget(covariant OutfitsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items) _recommendations = null;
    if (oldWidget.generationRequest != widget.generationRequest) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _generate();
      });
    }
  }

  ClothingSeason get _currentSeason {
    final month = DateTime.now().month;
    if (month >= 3 && month <= 5) return ClothingSeason.spring;
    if (month >= 6 && month <= 8) return ClothingSeason.summer;
    if (month >= 9 && month <= 11) return ClothingSeason.autumn;
    return ClothingSeason.winter;
  }

  Future<void> _generate() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final items = await widget.items;
      if (!mounted) return;
      final result = const OutfitEngine().recommend(
        wardrobe: items,
        occasion: _occasion,
        season: _currentSeason,
        weather: widget.weatherState.current,
      );
      setState(() {
        _recommendations = result;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _recommendations = null;
        _loading = false;
        _error = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    key: const PageStorageKey('outfits-scroll'),
    padding: const EdgeInsets.all(16),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Text(
              'Outfit inspiration',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            ListenableBuilder(
              listenable: widget.weatherState,
              builder: (context, _) {
                final state = widget.weatherState;
                final reading = state.current;
                return Text(
                  reading == null
                      ? 'Weather unavailable for ${state.city.name}. You can still generate outfits.'
                      : '${state.city.name}: ${reading.temperatureC.toStringAsFixed(1)}°C',
                );
              },
            ),
            DropdownButtonFormField<OutfitOccasion>(
              initialValue: _occasion,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Occasion'),
              items: [
                for (final occasion in OutfitOccasion.values)
                  DropdownMenuItem(
                    value: occasion,
                    child: Text(occasion.label),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    _occasion = value;
                    _recommendations = null;
                  });
                }
              },
            ),
            FilledButton(
              onPressed: _loading ? null : _generate,
              child: const Text(
                'Generate Outfits',
                textAlign: TextAlign.center,
              ),
            ),
            if (_loading)
              const LinearProgressIndicator(
                semanticsLabel: 'Generating outfits',
              ),
            if (_error)
              const Text('Could not load your wardrobe. Please try again.'),
            if (_recommendations == null && !_loading && !_error)
              const Text(
                'Choose an occasion and generate outfits from your wardrobe.',
              ),
            if (_recommendations case final results?) ...[
              if (results.isEmpty)
                const Text(
                  'Not enough clothing yet. Add a top and bottom or a dress, plus shoes.',
                ),
              if (results.isNotEmpty && !results.first.weatherConsidered)
                const Text(
                  'Weather was not considered for these recommendations.',
                ),
              for (var index = 0; index < results.length; index++)
                _outfitCard(context, index + 1, results[index]),
            ],
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).pushNamed(favoritesRoute),
              icon: const Icon(Icons.favorite_outline),
              label: const Text('Favorites'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _outfitCard(
    BuildContext context,
    int rank,
    OutfitRecommendation outfit,
  ) => Card.outlined(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text('Outfit $rank', style: Theme.of(context).textTheme.titleMedium),
          for (final item in outfit.items)
            Row(
              children: [
                SizedBox.square(
                  dimension: 64,
                  child: ClothingImage(
                    reference: item.imageReference,
                    label: 'Photo of ${item.name}',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text('${item.name} · ${item.category.label}')),
              ],
            ),
        ],
      ),
    ),
  );
}
