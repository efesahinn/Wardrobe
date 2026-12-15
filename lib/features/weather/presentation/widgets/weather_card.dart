import 'package:flutter/material.dart';

import '../../domain/weather.dart';

class WeatherCard extends StatefulWidget {
  const WeatherCard({super.key, required this.service});

  final WeatherService service;

  @override
  State<WeatherCard> createState() => _WeatherCardState();
}

class _WeatherCardState extends State<WeatherCard> {
  WeatherCity _city = WeatherCity.izmir;
  CurrentWeather? _weather;
  bool _loading = true;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final requestId = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final weather = await widget.service.fetchCurrent(_city);
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _weather = weather;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _error = 'Weather unavailable. Please try again.';
        _loading = false;
      });
    }
  }

  Future<void> _selectCity() async {
    final city = await showDialog<WeatherCity>(
      context: context,
      builder: (context) => _CityDialog(service: widget.service),
    );
    if (city == null || !mounted) return;
    setState(() {
      _city = city;
      _weather = null;
    });
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final weather = _weather;
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Row(
              children: [
                const Icon(Icons.cloud_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Weather · ${_city.name}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Choose city',
                  onPressed: _selectCity,
                  icon: const Icon(Icons.location_city_outlined),
                ),
                IconButton(
                  tooltip: 'Refresh weather',
                  onPressed: _loading ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (_loading)
              const LinearProgressIndicator(semanticsLabel: 'Loading weather'),
            if (_error != null) Text(_error!),
            if (weather != null)
              Text(
                '${weather.temperatureC.toStringAsFixed(1)}°C · Feels like ${weather.apparentTemperatureC.toStringAsFixed(1)}°C · '
                'Precipitation ${weather.precipitationMm.toStringAsFixed(1)} mm · Weather code ${weather.weatherCode}',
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
