import 'package:flutter/material.dart';

import '../../../../core/routing/route_paths.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../outfit_recommendations/domain/outfit_journal.dart';
import '../../../wardrobe/domain/clothing_item.dart';
import '../../../wardrobe/data/demo_wardrobe_importer.dart';
import '../../domain/profile_preferences.dart';
import '../widgets/wardrobe_insights_card.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.store,
    required this.items,
    this.demoImporter,
    this.womenswearImporter,
    this.womenTestMode = false,
    this.onWomenTestModeChanged,
    this.onWardrobeChanged,
    this.journal,
    this.journalVersion = 0,
    this.onReuseOutfit,
    this.onJournalChanged,
    this.onPreferencesChanged,
  });

  final ProfileStore store;
  final Future<List<ClothingItem>> items;
  final DemoWardrobeImporter? demoImporter;
  final DemoWardrobeImporter? womenswearImporter;
  final bool womenTestMode;
  final ValueChanged<bool>? onWomenTestModeChanged;
  final VoidCallback? onWardrobeChanged;
  final OutfitJournal? journal;
  final int journalVersion;
  final ValueChanged<OutfitEntry>? onReuseOutfit;
  final VoidCallback? onJournalChanged;
  final ValueChanged<ProfilePreferences>? onPreferencesChanged;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  ProfilePreferences _preferences = const ProfilePreferences();
  bool _loading = true;
  bool _saving = false;
  bool _importing = false;
  String? _importMessage;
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
        widget.onPreferencesChanged?.call(preferences);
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

  Future<void> _openJournal(String route) async {
    final entry = await Navigator.of(context).pushNamed(route);
    if (!mounted) return;

    setState(() {
      _history = widget.journal?.history();
    });

    widget.onJournalChanged?.call();

    if (entry is OutfitEntry) {
      widget.onReuseOutfit?.call(entry);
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
      if (mounted) {
        setState(() => _preferences = value);
        widget.onPreferencesChanged?.call(value);
      }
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

  Future<void> _importDemo(DemoWardrobeImporter importer) async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _importMessage = null;
    });
    try {
      final result = await importer.import();
      if (!mounted) return;
      if (result.imported > 0) widget.onWardrobeChanged?.call();
      setState(() {
        _importMessage =
            '${result.imported} imported, ${result.skipped} already present.';
        if (result.failures.isNotEmpty) {
          _importMessage =
              '$_importMessage ${result.failures.length} failed: '
              '${result.failures.first} Retry to add missing items.';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _importMessage = 'Could not read the demo wardrobe. Check the bundled data and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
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
                      backgroundColor: appSelected,
                      foregroundColor: appInk,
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
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!widget.womenTestMode)
                  OutlinedButton.icon(
                    onPressed: () => _openJournal(favoritesRoute),
                    icon: const Icon(Icons.favorite_outline),
                    label: const Text('Favorites'),
                  ),
                if (!widget.womenTestMode)
                  OutlinedButton.icon(
                    onPressed: () => _openJournal(wearHistoryRoute),
                    icon: const Icon(Icons.history),
                    label: const Text('Wear History'),
                  ),
                if (widget.demoImporter != null)
                  OutlinedButton.icon(
                    onPressed: _importing
                        ? null
                        : () => _importDemo(widget.demoImporter!),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Import Demo Wardrobe'),
                  ),
                if (widget.womenswearImporter != null)
                  OutlinedButton.icon(
                    onPressed: _importing
                        ? null
                        : () => _importDemo(widget.womenswearImporter!),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text("Import Women's Demo Wardrobe"),
                  ),
              ],
            ),
            if (_importing)
              const LinearProgressIndicator(
                semanticsLabel: 'Importing demo wardrobe',
              ),
            if (_importMessage != null)
              Semantics(liveRegion: true, child: Text(_importMessage!)),
            if (widget.onWomenTestModeChanged != null)
              SwitchListTile.adaptive(
                title: const Text("Women's demo test wardrobe"),
                subtitle: const Text(
                  'Show only imported women’s demo items in Wardrobe and Outfits. '
                  'Testing is read-only; your clothing and journal stay untouched.',
                ),
                value: widget.womenTestMode,
                onChanged: widget.onWomenTestModeChanged,
              ),
            if (!widget.womenTestMode && _history != null)
              FutureBuilder<List<OutfitEntry>>(
                future: _history,
                builder: (context, history) =>
                    FutureBuilder<List<ClothingItem>>(
                      future: widget.items,
                      builder: (context, wardrobe) {
                        if (history.hasError || wardrobe.hasError) {
                          return const Text('Insights unavailable.');
                        }
                        if (!history.hasData || !wardrobe.hasData) {
                          return const LinearProgressIndicator(
                            semanticsLabel: 'Loading insights',
                          );
                        }
                        return WardrobeInsightsCard(
                          items: wardrobe.data!,
                          history: history.data!,
                        );
                      },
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
