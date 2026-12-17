import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/weather.dart';
import '../../domain/weather_state.dart';
import '../weather_condition.dart';

class WeatherCard extends StatelessWidget {
  const WeatherCard({super.key, required this.state});

  final WeatherState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _buildCard(context),
  );

  Widget _buildCard(BuildContext context) {
    final weather = state.current;
    final condition = weather == null
        ? null
        : weatherCondition(weather.weatherCode);
    return Card.outlined(
      margin: EdgeInsets.zero,
      color: weatherCardColor,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Row(
              children: [
                Icon(condition?.icon ?? Icons.cloud_outlined, size: 30),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Weather · ${state.city.name}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Choose city',
                  onPressed: () async {
                    final city = await showDialog<WeatherCity>(
                      context: context,
                      builder: (context) => _CityDialog(service: state.service),
                    );
                    if (city != null) await state.selectCity(city);
                  },
                  icon: const Icon(Icons.location_city_outlined),
                ),
                IconButton(
                  tooltip: 'Refresh weather',
                  onPressed: state.loading ? null : state.refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (state.loading)
              const LinearProgressIndicator(semanticsLabel: 'Loading weather'),
            if (state.error)
              const Text('Weather unavailable. Please try again.'),
            if (weather != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${weather.temperatureC.toStringAsFixed(1)}°C',
                    style: Theme.of(context).textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    condition!.label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    'Feels like ${weather.apparentTemperatureC.toStringAsFixed(1)}°C · '
                    'Precipitation ${weather.precipitationMm.toStringAsFixed(1)} mm',
                  ),
                ],
              ),
            Text(
              'Weather data by Open-Meteo',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _CityDialog extends StatefulWidget {
  const _CityDialog({required this.service});
  final WeatherService service;

  @override
  State<_CityDialog> createState() => _CityDialogState();
}

class _CityDialogState extends State<_CityDialog> {
  final _controller = TextEditingController();
  List<WeatherCity> _results = [];
  String? _message;
  bool _loading = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_controller.text.trim().length < 2) {
      setState(() => _message = 'Enter at least two characters.');
      return;
    }
    setState(() {
      _loading = true;
      _message = null;
      _results = [];
    });
    try {
      final results = await widget.service.searchCities(_controller.text);
      if (!mounted) return;
      setState(() {
        _results = results;
        _loading = false;
        _message = results.isEmpty ? 'No cities found.' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = 'Could not search cities. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Choose city'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _controller,
            decoration: const InputDecoration(labelText: 'City'),
            onSubmitted: (_) => _search(),
          ),
          const SizedBox(height: 8),
          if (_loading) const LinearProgressIndicator(),
          if (_message != null) Text(_message!),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final city in _results)
                  ListTile(
                    title: Text(city.name),
                    subtitle: Text(city.country),
                    onTap: () => Navigator.pop(context, city),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _loading ? null : _search,
        child: const Text('Search'),
      ),
    ],
  );
}
