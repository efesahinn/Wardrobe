import 'package:flutter/material.dart';

import '../../../../core/routing/route_paths.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../outfit_recommendations/domain/outfit_engine.dart';
import '../../../outfit_recommendations/domain/outfit_journal.dart';
import '../../../wardrobe/domain/clothing_item.dart';
import '../../domain/profile_preferences.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.store,
    required this.items,
    this.journal,
    this.journalVersion = 0,
  });

  final ProfileStore store;
  final Future<List<ClothingItem>> items;
  final OutfitJournal? journal;
  final int journalVersion;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  ProfilePreferences _preferences = const ProfilePreferences();
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Future<List<OutfitEntry>>? _history;

  @override
  void initState() {
    super.initState();
    _history = widget.journal?.history();
    _load();
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.journalVersion != widget.journalVersion ||
        oldWidget.journal != widget.journal) {
      _history = widget.journal?.history();
    }
  }

  Future<void> _load() async {
    try {
      final preferences = await widget.store.load();
      if (mounted) {
        setState(() {
          _preferences = preferences;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load your profile.';
        });
      }
    }
  }

  Future<void> _save(ProfilePreferences value) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.save(value);
      if (mounted) setState(() => _preferences = value);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save your profile. Try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editName() async {
    var enteredName = _preferences.displayName;
    final formKey = GlobalKey<FormState>();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit display name'),
        content: Form(
          key: formKey,
          child: TextFormField(
            initialValue: enteredName,
            onChanged: (value) => enteredName = value,
            autofocus: true,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'Display name'),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Enter a display name.'
                : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(context, enteredName.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name != null && mounted) {
      await _save(
        ProfilePreferences(displayName: name, styles: _preferences.styles),
      );
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    key: const PageStorageKey('profile-scroll'),
    padding: const EdgeInsets.all(16),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Text(
              'Your profile',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            Card.outlined(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 32,
                      backgroundColor: appSage,
                      foregroundColor: appPrimary,
                      child: _loading
                          ? const Icon(Icons.person_outline)
                          : Text(
                              _preferences.displayName
                                  .substring(0, 1)
                                  .toUpperCase(),
                            ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _loading
                                ? 'Loading profile…'
                                : _preferences.displayName,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          FutureBuilder<List<ClothingItem>>(
                            future: widget.items,
                            builder: (context, snapshot) => Text(
                              snapshot.hasData
                                  ? '${snapshot.data!.length} items in your wardrobe'
                                  : snapshot.hasError
                                  ? 'Wardrobe count unavailable'
                                  : 'Loading wardrobe…',
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Edit display name',
                      onPressed: _loading || _saving ? null : _editName,
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  ],
                ),
              ),
            ),
            Card.outlined(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Text(
                      'Style preferences',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final style in OutfitOccasion.values)
                          FilterChip(
                            label: Text(style.label),
                            selected: _preferences.styles.contains(style),
                            onSelected: _loading || _saving
                                ? null
                                : (selected) {
                                    final styles = {..._preferences.styles};
                                    if (selected) {
                                      styles.add(style);
                                    } else {
                                      styles.remove(style);
                                    }
                                    _save(
                                      ProfilePreferences(
                                        displayName: _preferences.displayName,
                                        styles: Set.unmodifiable(styles),
                                      ),
                                    );
                                  },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.of(context).pushNamed(favoritesRoute),
                  icon: const Icon(Icons.favorite_outline),
                  label: const Text('Favorites'),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.of(context).pushNamed(wearHistoryRoute),
                  icon: const Icon(Icons.history),
                  label: const Text('Wear History'),
                ),
              ],
            ),
            if (_history != null)
              Card.outlined(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Clothing usage',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      FutureBuilder<List<OutfitEntry>>(
                        future: _history,
                        builder: (context, history) =>
                            FutureBuilder<List<ClothingItem>>(
                              future: widget.items,
                              builder: (context, wardrobe) {
                                if (history.hasError || wardrobe.hasError) {
                                  return const Text('Usage unavailable.');
                                }
                                if (!history.hasData || !wardrobe.hasData) {
                                  return const Text('Loading usage…');
                                }
                                final usage = calculateUsage(
                                  history.data!,
                                  wardrobe.data!.map((item) => item.id),
                                  DateTime.now(),
                                );
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'This week: ${usage.weekTotal} item wears',
                                    ),
                                    Text(
                                      'This month: ${usage.monthTotal} item wears',
                                    ),
                                    for (final item in wardrobe.data!)
                                      Text(
                                        '${item.name}: ${usage.week[item.id] ?? 0} this week · ${usage.month[item.id] ?? 0} this month',
                                      ),
                                  ],
                                );
                              },
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_saving)
              const LinearProgressIndicator(semanticsLabel: 'Saving profile'),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    ),
  );
}
