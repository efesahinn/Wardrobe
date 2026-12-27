import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../../core/constants/app_constants.dart';
import '../../../../core/network/ai_failure.dart';
import '../../../../core/routing/route_paths.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../calendar/domain/calendar_state.dart';
import '../../../calendar/domain/calendar_service.dart';
import '../../../smart_generate_v3/smart_generate_v3.dart';
import '../../../wardrobe/domain/clothing_item.dart';
import '../../../wardrobe/presentation/widgets/clothing_image.dart';
import '../../../weather/domain/weather_state.dart';
import '../../../weather/domain/weather.dart';
import '../../../weather/presentation/weather_condition.dart';
import '../../domain/outfit_engine.dart';
import '../../domain/outfit_selection.dart';
import '../../domain/calendar_occasion.dart';
import '../../domain/learned_compatibility.dart';
import '../../domain/outfit_journal.dart';
import '../../domain/stylist_service.dart';
import '../../data/in_memory_outfit_journal.dart';
import '../widgets/outfit_prompt_field.dart';
import '../widgets/occasion_row.dart';

enum _ResultSource { smart, ai, fallback, saved }

typedef _LocalRankingInput = (
  List<ClothingItem>,
  OutfitOccasion,
  ClothingSeason,
  CurrentWeather?,
  Set<OutfitOccasion>,
  LearnedCompatibility?,
);

({
  List<OutfitRecommendation> result,
  List<OutfitRecommendation> candidates,
  int learned,
  int rules,
})
_rankLocally(_LocalRankingInput input) {
  final (wardrobe, occasion, season, weather, styles, compatibility) = input;
  final diagnostics = ScoringDiagnostics();
  List<OutfitRecommendation> candidates = const [];
  final result = OutfitEngine(compatibility: compatibility).recommend(
    wardrobe: wardrobe,
    occasion: occasion,
    season: season,
    weather: weather,
    preferredStyles: styles,
    diagnostics: diagnostics,
    onRankedCandidates: (ranked) => candidates = balancedCandidatePool(ranked),
  );
  return (
    result: result,
    candidates: candidates,
    learned: diagnostics.learned,
    rules: diagnostics.rules,
  );
}

// Large rule-based fallback rankings must not block the Flutter UI isolate.
List<OutfitRecommendation> _rankRuleFallback(_LocalRankingInput input) {
  final (wardrobe, occasion, season, weather, styles, compatibility) = input;
  return OutfitEngine(compatibility: compatibility).recommend(
    wardrobe: wardrobe,
    occasion: occasion,
    season: season,
    weather: weather,
    preferredStyles: styles,
  );
}

class OutfitsScreen extends StatefulWidget {
  const OutfitsScreen({
    super.key,
    required this.items,
    required this.weatherState,
    this.generationRequest = 0,
    this.journal,
    this.onJournalChanged,
    this.stylistRequest = 0,
    this.stylistPrompt = '',
    this.stylistConsent = false,
    this.stylistService,
    this.reusedOutfit,
    this.reuseRequest = 0,
    this.calendarState,
    this.preferredStyles = const {},
    this.journalVersion = 0,
    this.compatibility,
    this.smartGenerateV3,
    this.readOnlyTestMode = false,
  });

  final Future<List<ClothingItem>> items;
  final WeatherState weatherState;
  final int generationRequest;
  final OutfitJournal? journal;
  final VoidCallback? onJournalChanged;
  final int stylistRequest;
  final String stylistPrompt;
  final bool stylistConsent;
  final StylistService? stylistService;
  final OutfitEntry? reusedOutfit;
  final int reuseRequest;
  final CalendarState? calendarState;
  final Set<OutfitOccasion> preferredStyles;
  final int journalVersion;

  /// Offline compatibility model for Smart Generate and Quick Swap. Null, or a
  /// future that completes with null, keeps the rule-only engine.
  final Future<LearnedCompatibility?>? compatibility;

  /// Experimental visual re-ranker. Null hides the switch and keeps
  /// Smart Generate exactly as v2.
  final SmartGenerateV3? smartGenerateV3;
  final bool readOnlyTestMode;

  @override
  State<OutfitsScreen> createState() => _OutfitsScreenState();
}

class _OutfitsScreenState extends State<OutfitsScreen> {
  OutfitOccasion _occasion = OutfitOccasion.casual;
  List<OutfitRecommendation>? _recommendations;
  bool _loading = false;
  bool _stylistRequestPending = false;
  bool _error = false;
  int _generationId = 0;
  String? _notice;
  List<String> _aiExplanations = const [];
  late String _weatherSignature;
  late final OutfitJournal _journal = widget.journal ?? InMemoryOutfitJournal();
  final Set<String> _worn = {};
  final Set<String> _pending = {};
  Set<OutfitOccasion> _preferredStyles = const {};
  bool _localResults = false;
  _ResultSource? _resultSource;
  final Set<String> _favoriteKeys = {};
  final Set<String> _savingFavorites = {};
  String? _acceptedCalendarReason;
  bool _calendarSuggestionHandled = false;
  late final TextEditingController _promptController = TextEditingController(
    text: widget.stylistPrompt,
  );
  LearnedCompatibility? _learned;
  bool _v3Enabled = false;
  List<OutfitRecommendation>? _rankedSmart;
  String? _smartRankingNotice;
  final Map<String, List<OutfitRecommendation>> _recentSmart = {};

  OutfitEngine get _engine => OutfitEngine(compatibility: _learned);

  /// Null when there is nothing to wait for, so the rule-only path keeps its
  /// original timing.
  Future<void>? _compatibilityReady() {
    final pending = widget.compatibility;
    if (pending == null || _learned != null) return null;
    return pending.then<void>(
      (model) => _learned = model,
      onError: (Object _) => _learned = null,
    );
  }

  String _wearKey(OutfitRecommendation outfit) =>
      '${DateTime.now().toIso8601String().substring(0, 10)}:${_occasion.name}:'
      '${(outfit.items.map((item) => item.id).toList()..sort()).join('|')}';

  String _entryWearKey(OutfitEntry entry) =>
      '${entry.createdAt.toLocal().toIso8601String().substring(0, 10)}:'
      '${entry.occasion.name}:'
      '${(entry.pieces.map((piece) => piece.id).toList()..sort()).join('|')}';

  String _favoriteKey(OutfitOccasion occasion, Iterable<String> ids) =>
      '${occasion.name}:${(ids.toList()..sort()).join('|')}';

  Future<void> _refreshFavorites() async {
    try {
      final favorites = await _journal.favorites();
      if (!mounted) return;
      setState(() {
        _favoriteKeys
          ..clear()
          ..addAll(
            favorites.map(
              (entry) => _favoriteKey(
                entry.occasion,
                entry.pieces.map((piece) => piece.id),
              ),
            ),
          );
      });
    } catch (_) {
      // Saving still works when the current favorite state cannot be read.
    }
  }

  Future<void> _refreshWorn() async {
    try {
      final history = await _journal.history();
      if (!mounted) return;
      final today = DateTime.now().toIso8601String().substring(0, 10);
      setState(() {
        _worn
          ..clear()
          ..addAll(
            history
                .where((entry) => _entryWearKey(entry).startsWith('$today:'))
                .map(_entryWearKey),
          );
      });
    } catch (_) {
      // The action still uses the repository's duplicate protection.
    }
  }

  OccasionSuggestion? get _calendarSuggestion {
    final calendar = widget.calendarState;
    if (calendar == null || !calendar.connected) return null;
    return suggestOccasion(calendar.events, DateTime.now());
  }

  String get _weatherSummary {
    final state = widget.weatherState;
    final weather = state.current;
    if (weather == null) {
      return state.loading ? 'Loading weather...' : 'Weather unavailable';
    }
    return '${weather.temperatureC.toStringAsFixed(0)}°C · ${weatherCondition(weather.weatherCode).label}';
  }

  String get _calendarSummary {
    final state = widget.calendarState;
    if (state == null) return 'Calendar not connected';
    if (state.loading) return 'Loading calendar...';
    return switch (state.status) {
      CalendarStatus.ready when state.events.isNotEmpty =>
        '${state.events.first.title}${state.events.length > 1 ? ' · +${state.events.length - 1} more' : ''}',
      CalendarStatus.ready || CalendarStatus.empty => 'No events today',
      CalendarStatus.disconnected => 'Calendar not connected',
      CalendarStatus.denied => 'Calendar access denied',
      CalendarStatus.unsupported => 'Calendar unavailable',
      CalendarStatus.error => 'Calendar unavailable',
    };
  }

  void _onCalendarChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _saveFavorite(OutfitRecommendation outfit) async {
    if (widget.readOnlyTestMode) return;
    final key = _favoriteKey(_occasion, outfit.items.map((item) => item.id));
    if (_savingFavorites.contains(key) || _favoriteKeys.contains(key)) return;
    setState(() => _savingFavorites.add(key));
    try {
      final added = await _journal.saveFavorite(_occasion, outfit.items);
      if (!mounted) return;
      await _refreshFavorites();
      if (!mounted) return;
      widget.onJournalChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added
                ? 'Outfit saved to Favorites.'
                : 'Outfit is already in Favorites.',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save favorite.')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingFavorites.remove(key));
    }
  }

  Future<void> _logWear(OutfitRecommendation outfit) async {
    if (widget.readOnlyTestMode) return;
    final key = _wearKey(outfit);
    if (_pending.contains(key) || _worn.contains(key)) return;
    setState(() => _pending.add(key));
    try {
      final added = await _journal.logWear(_occasion, outfit.items, key);
      if (!mounted) return;
      setState(() => _worn.add(key));
      if (added) widget.onJournalChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added
                ? 'Outfit added to Wear History.'
                : 'Outfit already recorded today.',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not record outfit.')),
        );
      }
    } finally {
      if (mounted) setState(() => _pending.remove(key));
    }
  }

  String _signature(WeatherState state) {
    final reading = state.current;
    return '${state.city.latitude}:${state.city.longitude}:'
        '${reading?.temperatureC}:${reading?.apparentTemperatureC}:'
        '${reading?.precipitationMm}:${reading?.weatherCode}';
  }

  @override
  void initState() {
    super.initState();
    _loadV3Setting();
    _weatherSignature = _signature(widget.weatherState);
    widget.weatherState.addListener(_onWeatherChanged);
    widget.calendarState?.addListener(_onCalendarChanged);
    _refreshWorn();
    _refreshFavorites();
    if (widget.generationRequest > 0) _scheduleGenerate();
    if (widget.stylistRequest > 0) _scheduleStylist();
    if (widget.reuseRequest > 0 && widget.reusedOutfit != null) {
      _scheduleReuse(widget.reusedOutfit!);
    }
  }

  @override
  void didUpdateWidget(covariant OutfitsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.weatherState != widget.weatherState) {
      oldWidget.weatherState.removeListener(_onWeatherChanged);
      widget.weatherState.addListener(_onWeatherChanged);
      _weatherSignature = _signature(widget.weatherState);
      _invalidate();
    }
    if (oldWidget.calendarState != widget.calendarState) {
      oldWidget.calendarState?.removeListener(_onCalendarChanged);
      widget.calendarState?.addListener(_onCalendarChanged);
    }
    if (oldWidget.journalVersion != widget.journalVersion) {
      _refreshWorn();
      _refreshFavorites();
    }
    if (oldWidget.items != widget.items) {
      _recentSmart.clear();
      _invalidate();
    }
    if (oldWidget.generationRequest != widget.generationRequest) {
      _promptController.clear();
      _scheduleGenerate();
    }
    if (oldWidget.stylistRequest != widget.stylistRequest) {
      _promptController.text = widget.stylistPrompt;
      _scheduleStylist();
    }
    if (oldWidget.reuseRequest != widget.reuseRequest &&
        widget.reusedOutfit != null) {
      _scheduleReuse(widget.reusedOutfit!);
    }
  }

  @override
  void dispose() {
    widget.weatherState.removeListener(_onWeatherChanged);
    widget.calendarState?.removeListener(_onCalendarChanged);
    _promptController.dispose();
    super.dispose();
  }

  void _scheduleGenerate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _generate();
    });
  }

  void _scheduleStylist() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _generateStylist(widget.stylistPrompt, widget.stylistConsent);
      }
    });
  }

  void _scheduleReuse(OutfitEntry entry) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reuseSaved(entry);
    });
  }

  Future<void> _reuseSaved(OutfitEntry entry) async {
    final generation = ++_generationId;
    final itemsFuture = widget.items;
    try {
      final owned = {for (final item in await itemsFuture) item.id: item};
      if (!mounted ||
          generation != _generationId ||
          itemsFuture != widget.items) {
        return;
      }
      if (entry.pieces.any((piece) => !owned.containsKey(piece.id))) {
        setState(
          () => _notice =
              'A saved garment was removed. This outfit cannot be reused.',
        );
        return;
      }
      final pieces = entry.pieces.map((piece) => owned[piece.id]!).toList();
      if (!isCompleteOutfit(pieces)) {
        setState(
          () => _notice = 'Saved outfit is incomplete and cannot be reused.',
        );
        return;
      }
      await _refreshWorn();
      if (!mounted || generation != _generationId) return;
      _promptController.clear();
      setState(() {
        _occasion = entry.occasion;
        _recommendations = [
          OutfitRecommendation(pieces, 0, widget.weatherState.current != null),
        ];
        _aiExplanations = const [];
        _localResults = false;
        _resultSource = _ResultSource.saved;
        _notice = 'Saved outfit ready to edit or wear.';
        _loading = false;
        _error = false;
      });
    } catch (_) {
      if (mounted && generation == _generationId) {
        setState(() => _notice = 'Could not load saved outfit.');
      }
    }
  }

  Future<void> _openFavorites() async {
    if (widget.readOnlyTestMode) return;

    final entry = await Navigator.of(context)
        .pushNamed(favoritesRoute);

    if (mounted) await _refreshFavorites();

    if (mounted && entry is OutfitEntry) {
      await _reuseSaved(entry);
    }
  }

  Future<void> _submitStylist() async {
    if (_stylistRequestPending) return;
    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) {
      setState(() => _notice = 'Describe your outfit to use AI Stylist.');
      return;
    }
    _stylistRequestPending = true;
    try {
      setState(_invalidate);
      final consent =
          widget.stylistService?.isAvailable == true &&
          await requestStylistConsent(context);
      if (mounted) await _generateStylist(prompt, consent);
    } finally {
      _stylistRequestPending = false;
    }
  }

  void _onWeatherChanged() {
    final signature = _signature(widget.weatherState);
    if (signature == _weatherSignature) return;
    _weatherSignature = signature;
    setState(_invalidate);
  }

  void _invalidate() {
    _generationId++;
    _rankedSmart = null;
    _smartRankingNotice = null;
    _recommendations = null;
    _loading = false;
    _error = false;
    _notice = null;
    _aiExplanations = const [];
    _localResults = false;
    _resultSource = null;
  }

  ClothingSeason get _currentSeason {
    final month = DateTime.now().month;
    if (month >= 3 && month <= 5) return ClothingSeason.spring;
    if (month >= 6 && month <= 8) return ClothingSeason.summer;
    if (month >= 9 && month <= 11) return ClothingSeason.autumn;
    return ClothingSeason.winter;
  }

  String get _suggestionContext =>
      '${_occasion.name}:$_weatherSignature:${_currentSeason.name}:$_v3Enabled';

  Future<void> _loadV3Setting() async {
    final v3 = widget.smartGenerateV3;
    if (v3 == null) return;
    try {
      final enabled = await v3.isEnabled();
      if (mounted) setState(() => _v3Enabled = enabled);
    } catch (_) {
      // Unreadable setting: the switch stays off.
    }
  }

  Future<void> _setV3Enabled(bool enabled) async {
    setState(() {
      _v3Enabled = enabled;
      _invalidate();
    });
    await widget.smartGenerateV3?.setEnabled(enabled);
  }

  Future<void> _generate({bool regenerate = false}) async {
    if (regenerate && _rankedSmart != null) {
      final recent = _recentSmart.putIfAbsent(_suggestionContext, () => []);
      final next = nextOutfit(_rankedSmart!, recent);
      if (next == null) {
        if (_rankedSmart!.isEmpty) {
          setState(() => _notice = 'No suitable outfit is available.');
          return;
        }
        setState(
          () => _notice =
              'No more distinct high-quality outfits for these conditions.',
        );
      } else {
        setState(() {
          _recommendations = [next];
          recent.add(next);
          _notice = _smartRankingNotice;
        });
      }
      return;
    }
    final generation = ++_generationId;
    final itemsFuture = widget.items;
    setState(() {
      _loading = true;
      _error = false;
      _notice = null;
      _aiExplanations = const [];
      _recommendations = null;
    });
    try {
      final wardrobe = await itemsFuture;
      final ready = _compatibilityReady();
      if (ready != null) await ready;
      final styles = widget.preferredStyles;
      if (!mounted ||
          generation != _generationId ||
          itemsFuture != widget.items) {
        return;
      }
      final eligible = eligibleForOutfit(
        wardrobe,
        _occasion,
        widget.weatherState.current?.temperatureC,
        _currentSeason,
        widget.weatherState.current,
      );
      final v3 = _v3Enabled ? widget.smartGenerateV3 : null;
      final input = (
        eligible,
        _occasion,
        _currentSeason,
        widget.weatherState.current,
        styles,
        _learned,
      );
      final local = eligible.length > 30
          ? await compute(_rankLocally, input)
          : _rankLocally(input);
      if (!mounted ||
          generation != _generationId ||
          itemsFuture != widget.items) {
        return;
      }
      final result = local.result;
      if (kDebugMode) {
        debugPrint(
          'smart_generate scoring=learned:${local.learned},rules:${local.rules} version=${_learned?.modelVersion ?? 'none'}',
        );
      }
      String? v3Notice;
      var ranked = local.candidates;
      if (v3 != null) {
        SmartGenerateV3Outcome outcome;
        try {
          outcome = await v3.rerank(
            v2Candidates: ranked,
            v2Result: result,
            wardrobe: eligible,
            diversify: (outfits) => outfits,
          );
          if (!outcome.usedVisual &&
              outcome.fallbackReason ==
                  'garment embeddings still being prepared') {
            if (mounted && generation == _generationId) {
              setState(
                () => _notice = 'Preparing visual model and garment photos…',
              );
            }
            try {
              await v3.whenIdle().timeout(const Duration(seconds: 30));
              if (!mounted || generation != _generationId) return;
              outcome = await v3.rerank(
                v2Candidates: ranked,
                v2Result: result,
                wardrobe: eligible,
                diversify: (outfits) => outfits,
              );
            } on TimeoutException {
              // Keep the existing v2 fallback if initial preparation is slow.
            }
          }
        } catch (error) {
          outcome = SmartGenerateV3Outcome(
            outfits: result,
            usedVisual: false,
            fallbackReason: 'unexpected error (${error.runtimeType})',
          );
        }
        if (!mounted ||
            generation != _generationId ||
            itemsFuture != widget.items) {
          return;
        }
        var visualUsed = false;
        if (outcome.usedVisual) {
          final allowed = local.candidates.map(outfitIdentity).toSet();
          final valid = outcome.outfits
              .where((outfit) => allowed.contains(outfitIdentity(outfit)))
              .toList();
          if (valid.isNotEmpty) {
            ranked = valid;
            visualUsed = true;
          }
        }
        v3Notice = visualUsed
            ? 'Experimental visual ranking (Smart Generate v3).'
            : 'Visual ranking unavailable: '
                  '${outcome.usedVisual ? 'invalid visual candidates' : outcome.fallbackReason}. '
                  'Showing Smart Generate v2.';
      }
      final recent = _recentSmart.putIfAbsent(_suggestionContext, () => []);
      final chosen = nextOutfit(ranked, recent);
      final shown = chosen ?? (recent.isEmpty ? null : recent.last);
      setState(() {
        _rankedSmart = ranked;
        _smartRankingNotice = v3Notice;
        if (chosen != null) recent.add(chosen);
        _preferredStyles = styles;
        _localResults = true;
        _resultSource = _ResultSource.smart;
        _recommendations = shown == null ? const [] : [shown];
        _notice = chosen == null && ranked.isNotEmpty
            ? 'No more distinct high-quality outfits for these conditions.'
            : v3Notice;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _generationId) return;
      setState(() {
        _recommendations = null;
        _loading = false;
        _error = true;
      });
    }
  }

  List<OutfitRecommendation> _validatedStylistOutfits(
    List<StylistOutfit> suggestions,
    List<ClothingItem> wardrobe,
  ) {
    if (suggestions.length > 3) {
      throw const FormatException('Invalid AI outfits.');
    }
    final owned = {for (final item in wardrobe) item.id: item};
    final seen = <String>{};
    return List.unmodifiable(
      suggestions.map((suggestion) {
        final ids = suggestion.items.map((item) => item.id).toList();
        if (ids.length < 2 ||
            ids.length > 5 ||
            ids.toSet().length != ids.length ||
            suggestion.explanation.trim().isEmpty ||
            suggestion.explanation.length > 160 ||
            ids.any((id) => !owned.containsKey(id))) {
          throw const FormatException('Invalid AI outfits.');
        }
        final pieces = ids.map((id) => owned[id]!).toList();
        if (!isCompleteOutfit(pieces) || !seen.add((ids..sort()).join('|'))) {
          throw const FormatException('Invalid AI outfits.');
        }
        return OutfitRecommendation(
          List.unmodifiable(pieces),
          0,
          widget.weatherState.current != null,
        );
      }),
    );
  }

  Future<void> _generateStylist(String prompt, bool consent) async {
    final generation = ++_generationId;
    final itemsFuture = widget.items;
    setState(() {
      _loading = true;
      _error = false;
      _notice = null;
      _aiExplanations = const [];
      _recommendations = null;
    });
    try {
      final wardrobe = await itemsFuture;
      final ready = _compatibilityReady();
      if (ready != null) await ready;
      final styles = widget.preferredStyles;
      if (!mounted ||
          generation != _generationId ||
          itemsFuture != widget.items) {
        return;
      }
      final service = widget.stylistService;
      _preferredStyles = styles;
      if (!consent || service == null || !service.isAvailable) {
        await _showRuleFallback(
          wardrobe,
          service == null || !service.isAvailable
              ? 'AI Stylist is not configured for this build. Supply a Worker URL and demo token. Showing rule-based outfits.'
              : 'AI upload was declined. Showing rule-based outfits.',
        );
        return;
      }
      try {
        final suggestions = await service
            .recommend(
              prompt: prompt,
              wardrobe: wardrobe,
              weather: widget.weatherState.current,
            )
            .timeout(const Duration(seconds: 27));
        if (!mounted ||
            generation != _generationId ||
            itemsFuture != widget.items) {
          return;
        }
        final results = _validatedStylistOutfits(suggestions, wardrobe);
        if (results.isEmpty) throw const FormatException('No AI outfits.');
        setState(() {
          _recommendations = results;
          _aiExplanations = List.unmodifiable(
            suggestions.map((item) => item.explanation.trim()),
          );
          _loading = false;
          _localResults = false;
          _resultSource = _ResultSource.ai;
          _notice = 'AI Stylist suggestions';
        });
      } on TimeoutException {
        if (mounted && generation == _generationId) {
          await _showRuleFallback(
            wardrobe,
            'AI Stylist timed out. Showing rule-based outfits.',
          );
        }
      } on AiHttpException catch (error) {
        if (mounted && generation == _generationId) {
          final reason = switch (error.kind) {
            AiFailureKind.authentication =>
              error.workerCode == 'unauthorized'
                  ? 'AI Stylist demo token was rejected by the Worker.'
                  : error.workerCode == 'upstream_authentication_failed'
                  ? 'Gemini API authentication failed inside the Worker.'
                  : 'AI Stylist access was denied.',
            AiFailureKind.quota => 'AI Stylist is rate limited.',
            AiFailureKind.timeout => 'AI Stylist timed out.',
            AiFailureKind.network => 'AI Stylist could not connect.',
            AiFailureKind.invalidResponse || AiFailureKind.invalidMetadata =>
              'AI Stylist returned invalid outfits.',
            AiFailureKind.server => 'AI Stylist service is unavailable.',
          };
          await _showRuleFallback(wardrobe, '$reason Showing rule-based outfits.');
        }
      } on SocketException {
        if (mounted && generation == _generationId) {
          await _showRuleFallback(
            wardrobe,
            'AI Stylist could not connect. Showing rule-based outfits.',
          );
        }
      } on http.ClientException {
        if (mounted && generation == _generationId) {
          await _showRuleFallback(
            wardrobe,
            'AI Stylist could not connect. Showing rule-based outfits.',
          );
        }
      } on FormatException {
        if (mounted && generation == _generationId) {
          await _showRuleFallback(
            wardrobe,
            'AI Stylist returned invalid outfits. Showing rule-based outfits.',
          );
        }
      } catch (_) {
        if (mounted && generation == _generationId) {
          await _showRuleFallback(
            wardrobe,
            'AI Stylist is unavailable. Showing rule-based outfits.',
          );
        }
      }
    } catch (_) {
      if (!mounted || generation != _generationId) return;
      setState(() {
        _loading = false;
        _error = true;
      });
    }
  }

  Future<void> _showRuleFallback(
    List<ClothingItem> wardrobe,
    String message,
  ) async {
    final generation = _generationId;
    final itemsFuture = widget.items;
    logAiFallback('stylist', 'rule_based');
    try {
      final eligible = eligibleForOutfit(
        wardrobe,
        _occasion,
        widget.weatherState.current?.temperatureC,
        _currentSeason,
        widget.weatherState.current,
      );
      final input = (
        eligible,
        _occasion,
        _currentSeason,
        widget.weatherState.current,
        _preferredStyles,
        _learned,
      );
      final recommendations = eligible.length > 30
          ? await compute(_rankRuleFallback, input)
          : _rankRuleFallback(input);
      if (!mounted ||
          generation != _generationId ||
          itemsFuture != widget.items) {
        return;
      }
      setState(() {
        _recommendations = recommendations;
        _localResults = true;
        _resultSource = _ResultSource.fallback;
        _aiExplanations = const [];
        _notice = message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted ||
          generation != _generationId ||
          itemsFuture != widget.items) {
        return;
      }
      setState(() {
        _recommendations = null;
        _loading = false;
        _error = true;
        _notice = 'Could not generate fallback outfits.';
      });
    }
  }

  Future<void> _showSwap(int outfitIndex, ClothingItem selected) async {
    final token = _generationId;
    final outfits = _recommendations;
    if (outfits == null || outfitIndex >= outfits.length) return;
    final wardrobe = await widget.items;
    final ready = _compatibilityReady();
    if (ready != null) await ready;
    if (!mounted || token != _generationId) return;
    final scoring = ScoringDiagnostics();
    var alternatives = _engine.rankAlternatives(
      outfit: outfits[outfitIndex],
      selected: selected,
      wardrobe: eligibleForOutfit(
        wardrobe,
        _occasion,
        widget.weatherState.current?.temperatureC,
        _currentSeason,
        widget.weatherState.current,
      ),
      occasion: _occasion,
      season: _currentSeason,
      weather: widget.weatherState.current,
      preferredStyles: _preferredStyles,
      diagnostics: scoring,
    );
    if (kDebugMode) {
      debugPrint(
        'quick_swap scoring=learned:${scoring.learned},rules:${scoring.rules} version=${_learned?.modelVersion ?? 'none'}',
      );
    }
    var swapRanking = 'Ranked by outfit compatibility (v2).';
    final v3 = _v3Enabled ? widget.smartGenerateV3 : null;
    if (v3 != null && alternatives.isNotEmpty) {
      final byKey = {
        for (final alternative in alternatives)
          outfitIdentity(alternative.outfit): alternative,
      };
      try {
        final outcome = await v3.rerank(
          v2Candidates: [for (final entry in alternatives) entry.outfit],
          v2Result: [for (final entry in alternatives) entry.outfit],
          wardrobe: wardrobe,
          diversify: (ranked) => ranked,
        );
        if (outcome.usedVisual) {
          alternatives = [
            for (final outfit in outcome.outfits)
              if (byKey.containsKey(outfitIdentity(outfit)))
                SwapAlternative(byKey[outfitIdentity(outfit)]!.item, outfit),
          ];
          swapRanking = 'Ranked with visual compatibility (v3).';
        }
      } catch (_) {
        // Local v2 order remains available when visual ranking fails.
      }
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Swap ${selected.name}',
                      style: Theme.of(sheetContext).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close alternatives',
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(swapRanking),
              if (alternatives.isEmpty)
                Text(
                  'No other ${selected.category.label.toLowerCase()} in your wardrobe.',
                ),
              for (final alternative in alternatives)
                ListTile(
                  leading: SizedBox.square(
                    dimension: 48,
                    child: ClothingImage(
                      reference: alternative.item.imageReference,
                      label: 'Photo of ${alternative.item.name}',
                    ),
                  ),
                  title: Text(alternative.item.name),
                  subtitle: Text('Match score ${alternative.outfit.score}'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (!mounted ||
                        token != _generationId ||
                        _recommendations == null) {
                      return;
                    }
                    setState(() {
                      final updated = [..._recommendations!];
                      updated[outfitIndex] = alternative.outfit;
                      _recommendations = updated;
                      if (_resultSource == _ResultSource.smart) {
                        _recentSmart
                            .putIfAbsent(_suggestionContext, () => [])
                            .add(alternative.outfit);
                      }
                      if (_aiExplanations.isNotEmpty) {
                        final explanations = [..._aiExplanations];
                        explanations[outfitIndex] = '';
                        _aiExplanations = explanations;
                      }
                    });
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _explanation(OutfitRecommendation outfit) {
    final styleMatch = outfit.items.any(
      (piece) => (piece.style ?? '').toLowerCase().contains(_occasion.name),
    );
    final criteria = <String>[
      if (styleMatch) '${_occasion.label.toLowerCase()} style',
      'season',
      'color',
      if (outfit.weatherConsidered) 'current weather',
    ];
    return 'Ranked by ${criteria.join(', ')}.';
  }

  /// Old state can survive a Flutter hot reload. Never render multiple Smart
  /// cards or a piece that is unsuitable for the current weather/occasion.
  List<OutfitRecommendation> _visibleResults(
    List<OutfitRecommendation> results,
  ) {
    if (_resultSource != _ResultSource.smart) return results;
    if (results.isEmpty) return results;
    final first = results.first;
    final eligible = eligibleForOutfit(
      first.items,
      _occasion,
      widget.weatherState.current?.temperatureC,
      _currentSeason,
      widget.weatherState.current,
    );
    return eligible.length == first.items.length ? [first] : const [];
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
          spacing: 12,
          children: [
            Text(
              appName,
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold, color: appInk),
            ),
            Text(
              'Outfits',
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(
              'SMART GENERATE',
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(letterSpacing: 1.4, color: appMuted),
            ),
            Card.outlined(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Text(
                      'An outfit for your day',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Weather',
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: appMuted),
                    ),
                    Text(
                      _weatherSummary,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      'Calendar',
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: appMuted),
                    ),
                    Text(
                      _calendarSummary,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (_calendarSuggestion case final suggestion?
                        when !_calendarSuggestionHandled)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Suggested: ${suggestion.occasion.label}. ${suggestion.reason}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() {
                              _occasion = suggestion.occasion;
                              _acceptedCalendarReason = suggestion.reason;
                              _calendarSuggestionHandled = true;
                              _invalidate();
                            }),
                            child: const Text('Use'),
                          ),
                        ],
                      ),
                    const Divider(height: 16),
                    Text(
                      'Occasion',
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: appMuted),
                    ),
                    OccasionRow(
                      selected: {_occasion},
                      onSelected: (occasion) => setState(() {
                        _occasion = occasion;
                        _calendarSuggestionHandled = true;
                        _acceptedCalendarReason = null;
                        _invalidate();
                      }),
                    ),
                    const SizedBox(height: 8),
                    if (widget.smartGenerateV3 != null &&
                        smartGenerateV3Available)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Experimental: visual ranking (v3)'),
                        subtitle: const Text(
                          'Re-ranks Smart Generate outfits from garment photos, on this device. Off uses v2.',
                        ),
                        value: _v3Enabled,
                        onChanged: _setV3Enabled,
                      ),
                    FilledButton(
                      onPressed: _loading
                          ? null
                          : () => _generate(
                              regenerate: _resultSource == _ResultSource.smart,
                            ),
                      child: Text(
                        _resultSource == _ResultSource.smart
                            ? 'Regenerate Outfit'
                            : 'Generate Outfits',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.readOnlyTestMode)
              const Text(
                "Women's demo test mode · only imported women’s items are used. AI Stylist results are read-only.",
              ),
            // Test mode still allows AI suggestions; journal actions remain hidden.
              Text(
                'AI STYLIST',
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(letterSpacing: 1.4, color: appMuted),
              ),
              Card.outlined(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Text(
                        'Describe your look',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const Text('Ask for an outfit in your own words.'),
                      OutfitPromptField(
                        controller: _promptController,
                        aiOnly: true,
                      ),
                      FilledButton(
                        onPressed: _submitStylist,
                        child: const Text('Generate with AI'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_loading)
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(semanticsLabel: 'Generating outfits'),
                  Text('Finding your best outfit…'),
                ],
              ),
            if (_notice != null) Text(_notice!),
            if (_acceptedCalendarReason != null) Text(_acceptedCalendarReason!),
            if (_error)
              const Text('Could not load your wardrobe. Please try again.'),
            if (_recommendations == null && !_loading && !_error)
              const Text(
                'Choose a method to generate outfits from your wardrobe.',
              ),
            if (_recommendations case final results?) ...[
              if (results.isNotEmpty && _visibleResults(results).isEmpty)
                const Text(
                  'This outfit no longer suits the current conditions. '
                  'Generate again.',
                ),
              if (results.isNotEmpty &&
                  _localResults &&
                  _preferredStyles.isNotEmpty)
                Text(
                  'Ranked with your saved style preferences for ${_occasion.label}.',
                ),
              if (results.isEmpty)
                Text(
                  'Not enough suitable clothing for ${_occasion.label}. '
                  'Add a top and bottom or a dress, plus suitable shoes.',
                ),
              if (results.isNotEmpty && !results.first.weatherConsidered)
                const Text(
                  'Weather was not considered for these recommendations.',
                ),
              for (final (index, outfit) in _visibleResults(results).indexed)
                _outfitCard(context, index, outfit),
            ],
            if (!widget.readOnlyTestMode)
              OutlinedButton.icon(
                onPressed: _openFavorites,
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
    int index,
    OutfitRecommendation outfit,
  ) {
    final favoriteKey = _favoriteKey(
      _occasion,
      outfit.items.map((item) => item.id),
    );
    final isFavorite = _favoriteKeys.contains(favoriteKey);
    return Card.outlined(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(
              switch (_resultSource) {
                _ResultSource.ai => 'AI STYLIST · YOUR OUTFIT',
                _ResultSource.fallback => 'RULE-BASED FALLBACK · YOUR OUTFIT',
                _ResultSource.saved => 'SAVED OUTFIT',
                _ => 'SMART GENERATE · YOUR OUTFIT',
              },
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: appMuted, letterSpacing: 1.1),
            ),
            Text(
              'Outfit ${index + 1}',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(
              _aiExplanations.length > index &&
                      _aiExplanations[index].isNotEmpty
                  ? _aiExplanations[index]
                  : _explanation(outfit),
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: appMuted),
            ),
            if (!widget.readOnlyTestMode)
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton.outlined(
                    tooltip: isFavorite
                        ? 'Saved to Favorites'
                        : 'Save Favorite',
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    onPressed:
                        isFavorite || _savingFavorites.contains(favoriteKey)
                        ? null
                        : () => _saveFavorite(outfit),
                    icon: Icon(
                      isFavorite ? Icons.favorite : Icons.favorite_border,
                    ),
                  ),
                  FilledButton.icon(
                    onPressed:
                        _pending.contains(_wearKey(outfit)) ||
                            _worn.contains(_wearKey(outfit))
                        ? null
                        : () => _logWear(outfit),
                    icon: const Icon(Icons.check),
                    label: Text(
                      _worn.contains(_wearKey(outfit)) ? 'Worn' : 'I Wore This',
                    ),
                  ),
                ],
              ),
            LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(1);
                final columns = constraints.maxWidth >= 280 && scale < 2.3
                    ? 2
                    : 1;
                const gap = 8.0;
                final width =
                    (constraints.maxWidth - (columns - 1) * gap) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final item in outfit.items)
                      SizedBox(
                        width: width,
                        child: Card.filled(
                          key: ValueKey('outfit-${index + 1}-${item.id}'),
                          margin: EdgeInsets.zero,
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerLow,
                          clipBehavior: Clip.antiAlias,
                          child: Semantics(
                            label: 'Swap ${item.name}',
                            button: true,
                            child: InkWell(
                              onTap: () => _showSwap(index, item),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SizedBox(
                                    height: 124,
                                    child: ClothingImage(
                                      reference: item.imageReference,
                                      label: 'Photo of ${item.name}',
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(Icons.swap_horiz, size: 18),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
