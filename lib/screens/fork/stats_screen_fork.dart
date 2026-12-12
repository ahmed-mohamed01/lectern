// Fork copy of upstream's `_StatsScreenState` (lib/screens/stats_screen.dart),
// restyled for BookOrbit. Upstream's `StatsScreen.createState` returns this
// state (one line). Upstream changes to `_StatsScreenState` are listed by
// scripts/fork/drift.py; port them here.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';

import '../../widgets/fork/mini_player.dart' show ForkOverCard, forkCardRoom, forkSwitcherInset, forkTabsRoom;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/expressive.dart';
import '../../providers/library_provider.dart';
import '../../services/audio_player_service.dart';
import '../../services/api_service.dart'; // Fork: BookOrbit cache invalidation.
import '../../services/device_time_zone.dart';
import '../../services/native_tab_bar.dart';
import '../../services/scoped_prefs.dart';
import '../../services/user_account_service.dart';
import '../../utils/desktop_workspace.dart';
import '../../widgets/absorb_page_header.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/finished_books_this_year_sheet.dart';
import '../../widgets/book_detail_sheet.dart';
import '../../widgets/stats_charts.dart';
import 'history_screen.dart';
import 'awards_view.dart';
import '../../widgets/fork/stats_media_pill.dart';
import '../../widgets/fork/activity_figures.dart';
import '../../widgets/day_sessions_sheet.dart';
import '../../widgets/fork/small_cover.dart';
import '../../widgets/fork/stats_session_row.dart';
import '../../widgets/overlay_toast.dart';
import '../../main.dart' show flatNotifier;
import '../../widgets/cover_glow.dart';
import '../../widgets/fork/theme/backdrop.dart'; // Fork
import '../../l10n/app_localizations.dart';
import '../stats_screen.dart';

/// The fork's Stats screen in place of upstream's (see `StatsScreen.createState`).
const bool kForkStats = true;

class ForkStatsScreenState extends State<StatsScreen>
    with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _stats;
  List<dynamic> _sessions = [];
  bool _isLoading = true;
  int _booksFinished = 0;
  int _episodesFinished = 0;
  int _booksFinishedThisYear = 0;
  int _episodesFinishedThisYear = 0;
  final Map<String, int> _goalMinutes = {
    for (final p in PlayerSettings.statsGoalPeriods) p: 0
  };
  int _bookGoal = 0;
  int _weekStart = 1;
  String _chartStyle = 'bar';
  int _chartRange = 7;
  List<String> _statsOrder = [];
  Set<String> _statsHidden = {};
  String? _selectedDayKey;
  // Which section owns the current day selection ('chart' or 'heatmap') so the
  // detail card only shows under the one that was tapped.
  String? _selectedSection;
  double _selectedDaySeconds = 0;
  double _timeSavedSeconds = 0;
  DateTime? _timeSavedSince;
  int _yirYear = DateTime.now().year;
  Map<String, dynamic>? _yirData;
  bool _yirLoading = false;
  int? _yirLoadedYear;
  // BookOrbit keeps listening and reading apart: 'all', 'listening' or
  // 'reading'.
  String _media = 'all';
  static const _kMedia = 'stats_media';
  ({String server, String phone})? _zoneMismatch;
  String? _zoneChecked;
  bool _zoneSaving = false;
  static const _kZoneDismissed = 'stats_zone_note_dismissed';
  late AnimationController _animController;

  // Fork: cache derived values until their inputs change, including midnight.
  final Map<String, Object?> _derived = {};
  Object? _derivedStats;
  Object? _derivedSessions;
  String? _derivedKey;
  int _statsLiveRevision = 0;

  T _memo<T>(String key, T Function() compute) {
    if (!_derived.containsKey(key)) _derived[key] = compute();
    return _derived[key] as T;
  }

  Widget _animate(Widget Function() build) => AnimatedBuilder(
        animation: _animValue,
        builder: (_, __) => build(),
      );

  // Fork: keep the current content visible while Stats catches up.
  void _tabsChanged() {
    setState(() {});
    if (forkStatsPane.value == ForkStatsPane.stats && _statsLiveRevision != forkActivityLiveRevision) {
      unawaited(_refreshLiveStats());
    }
  }

  Future<void> _refreshLiveStats() async {
    final api = context.read<AuthProvider>().apiService;
    if (api is! BookOrbitApiService) return;
    await api.forkHistoryForgetStats();
    if (mounted) await _loadStats();
  }

  // Recent sessions stays out of the reorderable sections: it loads more as
  // you scroll, so anything placed under it would never be reachable.
  static const _defaultSectionOrder = [
    'hero', 'goals', 'periods', 'activity', 'chart', 'heatmap', 'dayofweek', 'timeofday', 'top',
    'finished', 'sources', 'habits', 'yearreview',
  ];

  static const _monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  late Animation<double> _animValue;

  static const int _sessionsPerPage = 10;
  int _sessionsPage = 0;
  bool _hasMoreSessions = true;
  bool _isLoadingMoreSessions = false;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200));
    _animValue =
        CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic);
    _scrollController.addListener(_onScroll);
    PlayerSettings.settingsChanged.addListener(_onSettingsChanged);
    forkStatsPane.addListener(_tabsChanged);
    _loadStats();
    _loadGoalSettings();
    SharedPreferences.getInstance().then((prefs) {
      final media = prefs.getString(_kMedia);
      if (mounted && media != null && media != _media) setState(() => _media = media);
    });
  }

  void _setMedia(String media) {
    if (media == _media) return;
    setState(() {
      _media = media;
      _selectedDayKey = null;
      _selectedSection = null;
    });
    _animController
      ..reset()
      ..forward();
    SharedPreferences.getInstance().then((prefs) => prefs.setString(_kMedia, media));
  }

  /// The days the screen counts. On BookOrbit that is listening, reading or
  /// both, as picked at the top; elsewhere whatever the server sent.
  Map<String, dynamic> _countedDays(Map<String, dynamic> stats) {
    final bo = stats['bookOrbit'];
    if (bo is Map) {
      final picked = switch (_media) {
        'listening' => bo['listenDays'],
        'reading' => bo['readDays'],
        _ => null,
      };
      if (picked is Map<String, dynamic>) return picked;
    }
    return _extractDailyMap(stats);
  }

  int get _bookGoalOrServer {
    if (_bookGoal > 0) return _bookGoal;
    final bo = _stats?['bookOrbit'];
    return bo is Map ? (bo['goalBooks'] as num?)?.toInt() ?? 0 : 0;
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    PlayerSettings.settingsChanged.removeListener(_onSettingsChanged);
    forkStatsPane.removeListener(_tabsChanged);
    _scrollController.dispose();
    _animController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 300) {
      _loadMoreSessions();
    }
  }

  Future<void> _loadMoreSessions() async {
    if (_isLoadingMoreSessions || !_hasMoreSessions) return;
    final api = context.read<AuthProvider>().apiService;
    if (api == null) return;
    setState(() => _isLoadingMoreSessions = true);
    final nextPage = _sessionsPage + 1;
    final data = await api.getListeningSessions(
        page: nextPage, itemsPerPage: _sessionsPerPage);
    if (!mounted) return;
    final fetched = data?['sessions'] as List<dynamic>? ?? [];
    setState(() {
      if (fetched.isNotEmpty) {
        _sessions = [..._sessions, ...fetched];
        _sessionsPage = nextPage;
      }
      if (fetched.length < _sessionsPerPage) _hasMoreSessions = false;
      _isLoadingMoreSessions = false;
    });
  }

  void _onSettingsChanged() => _loadGoalSettings();

  Future<void> _loadGoalSettings() async {
    final minutes = <String, int>{
      for (final p in PlayerSettings.statsGoalPeriods)
        p: await PlayerSettings.getStatsGoalMinutesFor(p)
    };
    final books = await PlayerSettings.getStatsBookGoal();
    final weekStart = await PlayerSettings.getStatsWeekStart();
    final chartStyle = await PlayerSettings.getStatsChartStyle();
    final chartRange = await PlayerSettings.getStatsChartRange();
    final order = await PlayerSettings.getStatsSectionOrder();
    final hidden = await PlayerSettings.getStatsHiddenSections();
    final timeSaved = await PlayerSettings.getStatsTimeSaved();
    final timeSavedSince = await PlayerSettings.getStatsTimeSavedSince();
    if (!mounted) return;
    setState(() {
      if (chartStyle != _chartStyle || chartRange != _chartRange) {
        _selectedDayKey = null;
        _selectedSection = null;
      }
      _goalMinutes
        ..clear()
        ..addAll(minutes);
      _bookGoal = books;
      _weekStart = weekStart;
      _chartStyle = chartStyle;
      _chartRange = chartRange;
      _statsOrder = order;
      _statsHidden = hidden.toSet();
      _timeSavedSeconds = timeSaved;
      _timeSavedSince = timeSavedSince;
    });
  }

  Future<void> _loadYearReview(int year) async {
    final api = context.read<AuthProvider>().apiService;
    if (api == null) return;
    setState(() {
      _yirYear = year;
      _yirLoading = true;
    });
    final data = await api.getMyYearStats(year);
    if (!mounted) return;
    setState(() {
      _yirData = data;
      _yirLoadedYear = year;
      _yirLoading = false;
    });
  }

  void _selectDay(String section, String key, double seconds) {
    setState(() {
      if (_selectedSection == section && _selectedDayKey == key) {
        _selectedSection = null;
        _selectedDayKey = null;
      } else {
        _selectedSection = section;
        _selectedDayKey = key;
        _selectedDaySeconds = seconds;
      }
    });
  }

  /// Detail card for the tapped day, scoped to [section] so it only appears
  /// under the chart or the heatmap — whichever was tapped. Animates in/out.
  Widget _dayDetailSlot(ColorScheme cs, TextTheme tt, String section) {
    final show = _selectedSection == section && _selectedDayKey != null;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: show
          ? Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _dayDetailCard(cs, tt),
            )
          : const SizedBox(width: double.infinity),
    );
  }

  Widget _dayDetailCard(ColorScheme cs, TextTheme tt) {
    final parts = _selectedDayKey!.split('-');
    final date = DateTime(
        int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final l = AppLocalizations.of(context)!;
    final dateLabel = '${_dayLabel(date, l)}, ${months[date.month - 1]} ${date.day}';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.onSurface.withValues(alpha: 0.06)),
      ),
      child: Row(children: [
        Expanded(
          child: InkWell(
            onTap: () => _showDaySessions(date),
            borderRadius: BorderRadius.circular(10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.calendar_today_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(dateLabel,
                          style: tt.bodyMedium?.copyWith(
                              color: cs.onSurface,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(_formatDuration(_selectedDaySeconds),
                          style: tt.bodySmall?.copyWith(
                              color: cs.onSurface,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        l.statsViewSessions,
                        style: tt.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        InkWell(
          onTap: () => setState(() {
            _selectedSection = null;
            _selectedDayKey = null;
          }),
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(Icons.close_rounded,
                size: 16, color: cs.onSurface.withValues(alpha: 0.4)),
          ),
        ),
      ]),
    );
  }

  static const _kStats = 'cached_stats';
  static const _kSessions = 'cached_sessions';

  Future<void> _loadStats() async {
    final accountScope = UserAccountService().activeScopeKey;
    bool isActiveAccount() =>
        UserAccountService().activeScopeKey == accountScope;
    final api = context.read<AuthProvider>().apiService;
    final lib = context.read<LibraryProvider>();
    final prefs = await SharedPreferences.getInstance();
    final statsCacheKey = ScopedPrefs.keyForScope(accountScope, _kStats);
    final sessionsCacheKey = ScopedPrefs.keyForScope(accountScope, _kSessions);

    // The saved-by-speed counter banks while listening, so re-read it on
    // every load (incl. pull-to-refresh), not just at screen creation.
    final timeSaved = await PlayerSettings.getStatsTimeSaved();
    final timeSavedSince = await PlayerSettings.getStatsTimeSavedSince();
    if (!isActiveAccount()) return;
    if (mounted && (timeSaved != _timeSavedSeconds || timeSavedSince != _timeSavedSince)) {
      setState(() {
        _timeSavedSeconds = timeSaved;
        _timeSavedSince = timeSavedSince;
      });
    }

    // Load cached data first so the page renders immediately even offline.
    if (_isLoading) {
      final cachedStats = prefs.getString(statsCacheKey);
      final cachedSessions = prefs.getString(sessionsCacheKey);
      if (cachedStats != null) {
        final stats = jsonDecode(cachedStats) as Map<String, dynamic>;
        final sessions = cachedSessions != null
            ? (jsonDecode(cachedSessions) as List<dynamic>)
            : <dynamic>[];
        if (mounted) {
          setState(() {
            _stats = stats;
            _sessions = sessions;
            _booksFinished = lib.finishedBooksCount;
            _episodesFinished = lib.finishedEpisodesCount;
            _booksFinishedThisYear = lib.finishedBooksThisYearCount;
            _episodesFinishedThisYear = lib.finishedEpisodesThisYearCount;
            _isLoading = false;
          });
          _animController.reset();
          _animController.forward();
        }
      }
    }

    if (api == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    // Phase 1: load core stats from network and cache them.
    // Fork: a day refreshed during this request still needs a later Stats load.
    final liveRevision = forkActivityLiveRevision;
    final stats = await api.getListeningStats();
    if (!mounted || !isActiveAccount()) return;
    final finishedBooks = lib.finishedBooksCount;
    final finishedEpisodes = lib.finishedEpisodesCount;
    final finishedBooksYear = lib.finishedBooksThisYearCount;
    final finishedEpisodesYear = lib.finishedEpisodesThisYearCount;

    // Fork: encode after paint and avoid rewriting an unchanged cache.
    if (stats != null) {
      _statsLiveRevision = liveRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(Future<void>(() async {
          if (!isActiveAccount()) return;
          final encoded = jsonEncode(stats);
          if (prefs.getString(statsCacheKey) != encoded) {
            await prefs.setString(statsCacheKey, encoded);
          }
        }));
      });
    }

    if (stats != null) unawaited(_checkTimeZone(stats));
    if (mounted) {
      setState(() {
        _stats = stats ?? _stats; // keep cached if network failed
        _booksFinished = finishedBooks;
        _episodesFinished = finishedEpisodes;
        _booksFinishedThisYear = finishedBooksYear;
        _episodesFinishedThisYear = finishedEpisodesYear;
        _isLoading = false;
      });
      if (_animController.status != AnimationStatus.forward &&
          _animController.status != AnimationStatus.completed) {
        _animController.reset();
        _animController.forward();
      }
    }

    // Phase 2: load heavier sessions list in background and cache.
    final sessionsData =
        await api.getListeningSessions(page: 0, itemsPerPage: _sessionsPerPage);
    if (!mounted || !isActiveAccount()) return;
    final sessions = sessionsData?['sessions'] as List<dynamic>? ?? [];
    if (sessions.isNotEmpty) {
      prefs.setString(sessionsCacheKey, jsonEncode(sessions));
    }
    if (mounted) {
      setState(() {
        if (sessions.isNotEmpty) _sessions = sessions;
        _sessionsPage = 0;
        _hasMoreSessions = sessions.length >= _sessionsPerPage;
        _isLoadingMoreSessions = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Stack(children: [
        if (!flatNotifier.value) Positioned.fill(child: forkGlowOr(context, const CoverGlow())), // Fork
        SafeArea(
          // Under the floating tabs the stats scroll beneath them.
          bottom: !NativeTabBar.overPage,
          child: _isLoading
              ? Center(
                  child: AdaptiveSpinner(
                      strokeWidth: 2,
                      color: cs.onSurface.withValues(alpha: 0.24)))
              : _stats == null
                  ? _errorState(tt, cs, l)
                  : Stack(children: [
                      RefreshIndicator(
                      onRefresh: () async {
                        if (_stats!['bookOrbit'] != null && forkStatsPane.value == ForkStatsPane.awards) return ForkAwardsView.refresh();
                        setState(() => _isLoading = true);
                        await _loadStats();
                      },
                      color: cs.primary,
                      backgroundColor: cs.surfaceContainerHigh,
                      // Fork: only animated figures rebuild on each tick.
                      child: _buildContent(cs, tt, l),
                    ),
                      if (_stats!['bookOrbit'] != null && forkStatsPane.value == ForkStatsPane.stats)
                        Positioned(left: 0, right: 0, bottom: forkSwitcherInset + forkTabsRoom(context), child: ForkOverCard(inset: forkSwitcherInset, child: _mediaPill(l))),
                    ]),
        ),
      ]),
    );
  }

  Widget _errorState(TextTheme tt, ColorScheme cs, AppLocalizations l) {
    return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.signal_wifi_off_rounded,
          size: 48, color: cs.onSurface.withValues(alpha: 0.15)),
      const SizedBox(height: 12),
      Text(l.statsCouldNotLoad,
          style: tt.bodyMedium
              ?.copyWith(color: cs.onSurface.withValues(alpha: 0.38))),
      const SizedBox(height: 8),
      TextButton(
          onPressed: () {
            setState(() => _isLoading = true);
            _loadStats();
          },
          child: Text(l.retry)),
    ]));
  }

  Widget _buildContent(ColorScheme cs, TextTheme tt, AppLocalizations l) {
    final bo = _stats!['bookOrbit'] as Map<String, dynamic>?;
    // Fork: Activity does not construct any Stats sections.
    if (bo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ForkAwardsView.prefetch(context);
      });
    }
    if (bo != null && forkStatsPane.value == ForkStatsPane.activity) {
      return ForkActivityView(stats: _stats!, tabs: const ForkStatsTabs(), onChanged: _loadStats, pushed: widget.pushed);
    }
    if (bo != null && forkStatsPane.value == ForkStatsPane.awards) return ForkAwardsView(tabs: const ForkStatsTabs(), pushed: widget.pushed);
    final derivedKey = '$_media/$_chartRange/$_weekStart/${_dateKey(DateTime.now())}/${Localizations.localeOf(context)}';
    if (!identical(_derivedStats, _stats) || !identical(_derivedSessions, _sessions) || _derivedKey != derivedKey) {
      _derived.clear();
      _derivedStats = _stats;
      _derivedSessions = _sessions;
      _derivedKey = derivedKey;
    }
    final dailyMap = _memo('days', () => _countedDays(_stats!));
    final totalSeconds = _memo('total', () => bo != null
        ? dailyMap.values.fold<double>(0, (sum, v) => sum + _safeNum(v))
        : _safeNum(_stats!['totalTime']));
    final hourValues = _memo('hourValues', () => bo == null ? const <double>[] : _hourValues(bo['hours'] as List<dynamic>? ?? const []));
    final finishedMonths = _memo('finishedMonths', () => bo == null ? const <({DateTime month, int count})>[] : _finishedMonths(bo));
    final sources = (bo?['sources'] as List<dynamic>? ?? const []).whereType<Map<String, dynamic>>().toList();
    final habits = bo == null ? const <Widget>[] : _habitRows(cs, tt, l, bo);
    final genres = (bo?['genres'] as List<dynamic>? ?? const []).whereType<Map>().take(5).toList();
    final today = _memo('today', () => _todaySeconds(dailyMap));
    final thisWeek = _memo('thisWeek', () => _weekSeconds(dailyMap));
    final thisMonth = _memo('thisMonth', () => _monthSeconds(dailyMap));
    // Fork: BookOrbit's own streak for All, so it matches its web app.
    final boStreak = _media == 'all' && bo != null ? bo['streak'] as Map? : null;
    final streak = _memo('streak', () => (boStreak?['current'] as num?)?.toInt() ?? _currentStreak(dailyMap));
    final longestStreak = _memo('longestStreak', () => (boStreak?['longest'] as num?)?.toInt() ?? _longestStreak(dailyMap));
    final chartData = _memo('chartData', () => _lastNDays(dailyMap, _chartRange));
    final activeDays = _memo('activeDays', () => _activeDayCount(dailyMap));
    final avgDaily = _memo('avgDaily', () => _averageDailySeconds(dailyMap));
    final topItems = _memo('topItems', () => _topItems());

    if (!_statsHidden.contains('yearreview') &&
        _yirLoadedYear != _yirYear &&
        !_yirLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadYearReview(_yirYear);
      });
    }

    final sections = <String, List<Widget>>{
      'hero': [
        _animate(() => _heroStat(tt, cs, l, totalSeconds, bookOrbit: bo != null)),
        const SizedBox(height: 16),
      ],
      'goals': [
        if (_goalMinutes.values.any((m) => m > 0) || _bookGoalOrServer > 0) ...[
          _goalCard(cs, tt, l, today, thisWeek, thisMonth),
          const SizedBox(height: 16),
        ],
      ],
      'periods': [
        // Fork: plain figures, no tiles.
        Row(children: [
          Expanded(child: _periodCard(tt, cs, l.statsToday, today)),
          Expanded(child: _periodCard(tt, cs, 'This week', thisWeek)),
          Expanded(child: _periodCard(tt, cs, 'This month', thisMonth)),
        ]),
        const SizedBox(height: 28),
      ],
      'activity': [
        _sectionTitle(tt, cs, l.statsActivity),
        const SizedBox(height: 10),
        // Fork: plain centred figures instead of a card per number.
        ForkActivityFigures(
          streak: streak,
          best: longestStreak,
          lastSevenDays: [
            for (var i = 6; i >= 0; i--)
              _daySeconds(dailyMap, _dateKey(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day - i))) > 0,
          ],
          figures: [
            (value: '$_booksFinished', label: l.statsBooksFinished, onTap: null),
            (
              value: '$_booksFinishedThisYear',
              label: 'This year',
              onTap: _booksFinishedThisYear > 0
                  ? () async {
                      await showFinishedBooksThisYearSheet(context);
                      if (mounted) {
                        setState(() => _booksFinishedThisYear = context.read<LibraryProvider>().finishedBooksThisYearCount);
                      }
                    }
                  : null,
            ),
            if (_episodesFinished > 0) (value: '$_episodesFinished', label: l.statsEpisodesFinished, onTap: null),
            if (_episodesFinishedThisYear > 0)
              (value: '$_episodesFinishedThisYear', label: l.statsEpisodesThisYear, onTap: null),
            (value: '$activeDays', label: 'Days active', onTap: null),
            (value: _formatDuration(avgDaily), label: 'Per day', onTap: null),
          ],
          footer: _timeSavedSeconds >= 60
              ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Flexible(
                    child: Text(
                      [
                        '${_formatDuration(_timeSavedSeconds)} ${l.statsTimeSavedLabel}',
                        if (_timeSavedSince != null)
                          l.statsTimeSavedSince(MaterialLocalizations.of(context).formatMediumDate(_timeSavedSince!)),
                      ].join(' · '),
                      textAlign: TextAlign.center,
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.restart_alt_rounded, size: 18, color: cs.onSurfaceVariant),
                    tooltip: l.statsTimeSavedReset,
                    onPressed: _confirmResetTimeSaved,
                  ),
                ])
              : null,
        ),
        const SizedBox(height: 28),
      ],
      'chart': [
        _sectionTitle(tt, cs,
            _chartRange == 30 ? l.statsLast30Days : l.statsLast7Days),
        const SizedBox(height: 10),
        _animate(() => _chartCard(cs, tt, chartData)),
        _dayDetailSlot(cs, tt, 'chart'),
        const SizedBox(height: 28),
      ],
      'heatmap': [
        _sectionTitle(tt, cs, l.statsThisYearTitle),
        const SizedBox(height: 10),
        _heatmapCard(cs, l, _cardDeco(cs), dailyMap),
        _dayDetailSlot(cs, tt, 'heatmap'),
        const SizedBox(height: 28),
      ],
      'dayofweek': [
        _sectionTitle(tt, cs, l.statsDayOfWeek),
        const SizedBox(height: 10),
        _animate(() => _dayOfWeekChart(cs, tt, l, dailyMap)),
        const SizedBox(height: 28),
      ],
      'timeofday': [
        if (hourValues.any((v) => v > 0)) ...[
          _sectionTitle(tt, cs, l.statsTimeOfDay),
          const SizedBox(height: 10),
          _animate(() => _timeOfDayChart(cs, tt, l, hourValues)),
          const SizedBox(height: 28),
        ],
      ],
      'top': [
        if (topItems.isNotEmpty) ...[
          // BookOrbit's per-book totals take in reading as well.
          _sectionTitle(tt, cs, bo != null ? l.statsTopBooks : l.statsMostListened),
          const SizedBox(height: 10),
          // Fork: rows like Activity's, not a card per book.
          ...topItems.map((item) => _topItemCard(tt, cs, l, item)),
          SizedBox(height: genres.isEmpty ? 28 : 14),
        ],
        if (genres.isNotEmpty) ...[
          _yirTopList(cs, tt, l.statsTopGenres, genres, 'genre'),
          const SizedBox(height: 14),
        ],
      ],
      'finished': [
        if (finishedMonths.any((m) => m.count > 0)) ...[
          _sectionTitle(tt, cs, l.statsFinishedByMonth),
          const SizedBox(height: 10),
          _animate(() => _finishedChart(cs, tt, l, finishedMonths)),
          const SizedBox(height: 28),
        ],
      ],
      'sources': [
        if (sources.isNotEmpty) ...[
          _sectionTitle(tt, cs, l.statsWhereTitle),
          const SizedBox(height: 10),
          _animate(() => _sourcesCard(cs, tt, l, sources)),
          const SizedBox(height: 28),
        ],
      ],
      'habits': [
        if (habits.isNotEmpty) ...[
          _sectionTitle(tt, cs, l.statsHabits),
          const SizedBox(height: 10),
          Container(
            decoration: _cardDeco(cs),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: habits),
          ),
          const SizedBox(height: 28),
        ],
      ],
      'yearreview': _yearReviewSection(cs, tt),
    };

    final order = [
      ..._statsOrder.where(sections.containsKey),
      ..._defaultSectionOrder.where((id) => !_statsOrder.contains(id)),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 900;
        final desktopWorkspace = isDesktopWorkspace(context);
        final horizontalPadding = isWide ? 32.0 : 20.0;
        // Fork: session rows are created only as they scroll into view.
        final children = <Widget>[
          if (widget.pushed)
            Align(
              alignment: Alignment.centerLeft,
              child: Transform.translate(
                offset: const Offset(-12, 0),
                child: const BackButton(),
              ),
            ),
          AbsorbPageHeader(
            title: l.statsTitle,
            showBranding: !desktopWorkspace,
            padding: EdgeInsets.only(top: isWide ? 24 : 12),
          ),
          const SizedBox(height: 24),
          if (bo != null) const ForkStatsTabs(),
          if (bo != null) _mediaPicker(cs, tt, l, bo),
          for (final id in order)
            if (!_statsHidden.contains(id)) ...sections[id]!,
          if (_sessions.isNotEmpty) ...[
            _sectionTitle(tt, cs, l.statsRecentSessions),
            const SizedBox(height: 10),
          ],
        ];
        Widget column(Widget child) => isWide
            ? Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
                  child: child,
                ),
              )
            : child;
        return ListView.builder(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(horizontalPadding, 0, horizontalPadding,
              (bo != null ? 32 + forkStatsMediaPillClearance : 32) + forkCardRoom(context) + forkTabsRoom(context)),
          itemCount: children.length + _sessions.length + (_isLoadingMoreSessions ? 1 : 0),
          itemBuilder: (_, index) {
            if (index < children.length) return column(children[index]);
            final sessionIndex = index - children.length;
            if (sessionIndex < _sessions.length) return column(_buildSession(_sessions[sessionIndex]));
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: AdaptiveSpinner(
                      strokeWidth: 2,
                      color: cs.onSurface.withValues(alpha: 0.24)),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Shared card background used by the line chart and the heatmap.
  BoxDecoration _cardDeco(ColorScheme cs) => BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(10), // Fork: less rounded
        border: Border.all(color: cs.onSurface.withValues(alpha: 0.05)),
      );

  Widget _chartCard(ColorScheme cs, TextTheme tt, List<_DayData> chartData) {
    if (_chartStyle == 'line') {
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
        decoration: _cardDeco(cs),
        child: StatsLineChart(
          data: chartData
              .map((d) => ChartDay(label: d.label, dateKey: d.fullLabel, seconds: d.seconds))
              .toList(),
          todayKey: _dateKey(DateTime.now()),
          animValue: _animValue.value,
          lineColor: cs.primary,
          labelColor: cs.onSurface,
          todayColor: cs.primary,
          formatValue: _shortDuration,
          selectedIndex: _selectedSection == 'chart'
              ? chartData.indexWhere((d) => d.fullLabel == _selectedDayKey)
              : -1,
          onDaySelected: (i) => _selectDay('chart', chartData[i].fullLabel, chartData[i].seconds),
        ),
      );
    }
    return _barChart(chartData, cs, tt, dense: _chartRange > 10);
  }

  /// Average listening per weekday (across days that had any listening),
  /// today's weekday highlighted. Averages instead of totals so a year of
  /// Saturdays doesn't read like one monster day.
  Widget _dayOfWeekChart(ColorScheme cs, TextTheme tt, AppLocalizations l,
      Map<String, dynamic> dailyMap) {
    final labels = [
      l.statsScreenDayMon,
      l.statsScreenDayTue,
      l.statsScreenDayWed,
      l.statsScreenDayThu,
      l.statsScreenDayFri,
      l.statsScreenDaySat,
      l.statsScreenDaySun,
    ];
    // Fork: parse the calendar once, not on every animation tick.
    final values = _memo('weekdays', () {
      final sums = List.filled(7, 0.0);
      final counts = List.filled(7, 0);
      for (final e in dailyMap.entries) {
        final d = DateTime.tryParse(e.key);
        if (d == null) continue;
        final v = _safeNum(e.value);
        if (v <= 0) continue;
        sums[d.weekday - 1] += v;
        counts[d.weekday - 1]++;
      }
      return [
        for (var i = 0; i < 7; i++) counts[i] > 0 ? sums[i] / counts[i] : 0.0,
      ];
    });
    final maxVal = values.fold(0.0, (a, b) => a > b ? a : b);
    final barMax = maxVal > 0 ? maxVal : 1.0;
    final todayIdx = DateTime.now().weekday - 1;
    final anim = _animValue.value;

    return Container(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(10), // Fork: less rounded
        border: Border.all(color: cs.onSurface.withValues(alpha: 0.05)),
      ),
      child: Column(children: [
        SizedBox(
          height: 110,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                    child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (values[i] > 0)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(_formatDuration(values[i]),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      color: cs.onSurface.withValues(alpha: 0.35),
                                      fontSize: 8,
                                      fontWeight: FontWeight.w600))),
                        Container(
                          height: max(
                              (values[i] / barMax * anim).clamp(0.0, 1.0) * 72,
                              values[i] > 0 ? 4 : 2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(5),
                            color: i == todayIdx
                                ? cs.primary.withValues(alpha: 0.7)
                                : cs.onSurface.withValues(alpha: 0.12),
                          ),
                        ),
                      ]),
                )),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          for (var i = 0; i < 7; i++)
            Expanded(
                child: Text(labels[i],
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: i == todayIdx
                          ? cs.primary.withValues(alpha: 0.8)
                          : cs.onSurfaceVariant, // Fork: readable
                      fontSize: 11,
                      fontWeight:
                          i == todayIdx ? FontWeight.w600 : FontWeight.w400,
                    ))),
        ]),
      ]),
    );
  }

  Widget _heatmapCard(ColorScheme cs, AppLocalizations l, BoxDecoration deco,
      Map<String, dynamic> dailyMap) {
    // Fork: share the converted map across selections and rebuilds.
    final daily = _memo('heatmap', () => <String, double>{
      for (final e in dailyMap.entries) e.key: _safeNum(e.value),
    });
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
      decoration: deco,
      child: StatsHeatmap(
        dailySeconds: daily,
        fillColor: cs.primary,
        emptyColor: cs.onSurface.withValues(alpha: 0.06),
        labelColor: cs.onSurface,
        lessLabel: l.statsHeatmapLess,
        moreLabel: l.statsHeatmapMore,
        dayLabels: [
          l.statsScreenDayMon,
          l.statsScreenDayTue,
          l.statsScreenDayWed,
          l.statsScreenDayThu,
          l.statsScreenDayFri,
          l.statsScreenDaySat,
          l.statsScreenDaySun,
        ],
        selectedKey: _selectedSection == 'heatmap' ? _selectedDayKey : null,
        onDaySelected: (key, seconds) => _selectDay('heatmap', key, seconds),
      ),
    );
  }

  /// BookOrbit splits days at midnight in the account's time zone (UTC until
  /// someone sets it), so when that differs from the phone's, time late in
  /// the day lands on another day here. Checked once per zone BookOrbit
  /// reports.
  Future<void> _checkTimeZone(Map<String, dynamic>? stats) async {
    final server = (stats?['bookOrbit'] as Map?)?['timezone'] as String?;
    if (server == null || server.isEmpty || server == _zoneChecked) return;
    _zoneChecked = server;
    final phone = await DeviceTimeZone.compare(server);
    final dismissed = (await SharedPreferences.getInstance()).getString(_kZoneDismissed);
    if (!mounted) return;
    final show = phone != null && phone.differs && dismissed != '$server|${phone.id}';
    setState(() => _zoneMismatch = show ? (server: server, phone: phone.id) : null);
  }

  Future<void> _dismissZoneNote() async {
    final z = _zoneMismatch;
    if (z == null) return;
    setState(() => _zoneMismatch = null);
    (await SharedPreferences.getInstance()).setString(_kZoneDismissed, '${z.server}|${z.phone}');
  }

  Future<void> _usePhoneZone(String zone) async {
    final api = context.read<AuthProvider>().apiService;
    if (api == null) return;
    final l = AppLocalizations.of(context)!;
    setState(() => _zoneSaving = true);
    final ok = await api.setAccountTimeZone(zone);
    if (!mounted) return;
    setState(() {
      _zoneSaving = false;
      if (ok) _zoneMismatch = null;
    });
    if (!ok) {
      showOverlayToast(context, l.statsZoneFailed, icon: Icons.error_outline_rounded);
      return;
    }
    showOverlayToast(context, l.statsZoneSaved(zone), icon: Icons.schedule_rounded);
    setState(() => _isLoading = true);
    await _loadStats();
  }

  Widget _zoneNote(ColorScheme cs, TextTheme tt, AppLocalizations l, ({String server, String phone}) z) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.2)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.schedule_rounded, size: 18, color: cs.onSurfaceVariant),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(l.statsZoneMismatch(z.server, z.phone),
                style: tt.bodySmall?.copyWith(color: cs.onSurface)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: Icon(Icons.close_rounded, size: 18, color: cs.onSurfaceVariant),
            onPressed: _dismissZoneNote,
          ),
        ]),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _zoneSaving ? null : () => _usePhoneZone(z.phone),
            child: _zoneSaving
                ? const SizedBox(width: 16, height: 16, child: AdaptiveSpinner(strokeWidth: 2))
                : Text(l.statsZoneUse(z.phone)),
          ),
        ),
      ]),
    );
  }

  /// The All / Listening / Reading pick, floating at the bottom like the
  /// Library's tabs.
  Widget _mediaPill(AppLocalizations l) => ForkStatsMediaPill(
        value: _media,
        options: [
          (value: 'all', label: l.statsMediaAll),
          (value: 'listening', label: l.statsMediaListening),
          (value: 'reading', label: l.statsMediaReading),
        ],
        onChanged: _setMedia,
        hideOnScroll: !widget.pushed,
      );

  Widget _mediaPicker(ColorScheme cs, TextTheme tt, AppLocalizations l, Map<String, dynamic> bo) {
    final zone = _zoneMismatch;
    if (zone == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: _zoneNote(cs, tt, l, zone),
    );
  }

  /// Time per hour of the day over the last year, for what is picked at the
  /// top.
  List<double> _hourValues(List<dynamic> hours) {
    final values = List<double>.filled(24, 0);
    for (final h in hours.whereType<Map>()) {
      final i = (h['hour'] as num?)?.toInt();
      if (i == null || i < 0 || i > 23) continue;
      values[i] = switch (_media) {
        'listening' => _safeNum(h['listening']),
        'reading' => _safeNum(h['reading']),
        _ => _safeNum(h['listening']) + _safeNum(h['reading']),
      };
    }
    return values;
  }

  Widget _timeOfDayChart(ColorScheme cs, TextTheme tt, AppLocalizations l, List<double> values) {
    final maxVal = values.fold(0.0, max);
    final peak = values.indexOf(maxVal);
    final anim = _animValue.value;
    final ml = MaterialLocalizations.of(context);
    final h24 = MediaQuery.of(context).alwaysUse24HourFormat;
    String hourLabel(int h) =>
        ml.formatTimeOfDay(TimeOfDay(hour: h, minute: 0), alwaysUse24HourFormat: h24);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
      decoration: _cardDeco(cs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l.statsBusiestAround(hourLabel(peak)),
            style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        SizedBox(
          height: 80,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < 24; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: Container(
                    height: max((values[i] / maxVal * anim).clamp(0.0, 1.0) * 80, values[i] > 0 ? 3 : 2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      color: i == peak
                          ? cs.primary.withValues(alpha: 0.7)
                          : cs.onSurface.withValues(alpha: 0.12),
                    ),
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Row(children: [
          for (final h in const [0, 6, 12, 18])
            Expanded(
              child: Text(hourLabel(h),
                  style: TextStyle(color: cs.onSurface.withValues(alpha: 0.3), fontSize: 10)),
            ),
        ]),
      ]),
    );
  }

  /// The last twelve months, this one last, with the books finished in each.
  List<({DateTime month, int count})> _finishedMonths(Map<String, dynamic> bo) {
    final counts = <String, int>{};
    for (final m in (bo['finishedMonths'] as List<dynamic>? ?? const []).whereType<Map>()) {
      counts['${m['year']}-${m['month']}'] = (m['count'] as num?)?.toInt() ?? 0;
    }
    final now = DateTime.now();
    ({DateTime month, int count}) entry(DateTime d) => (month: d, count: counts['${d.year}-${d.month}'] ?? 0);
    return [for (var i = 11; i >= 0; i--) entry(DateTime(now.year, now.month - i))];
  }

  Widget _finishedChart(ColorScheme cs, TextTheme tt, AppLocalizations l,
      List<({DateTime month, int count})> months) {
    final maxCount = months.fold(0, (a, m) => max(a, m.count));
    final total = months.fold(0, (a, m) => a + m.count);
    final anim = _animValue.value;
    final locale = Localizations.localeOf(context).toString();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
      decoration: _cardDeco(cs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l.statsFinishedLast12(total),
            style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        SizedBox(
          height: 96,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < months.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    if (months[i].count > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('${months[i].count}',
                            style: TextStyle(
                                color: cs.onSurface.withValues(alpha: 0.45),
                                fontSize: 9,
                                fontWeight: FontWeight.w600)),
                      ),
                    Container(
                      height: max((months[i].count / max(maxCount, 1) * anim).clamp(0.0, 1.0) * 70,
                          months[i].count > 0 ? 4 : 2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        color: i == months.length - 1
                            ? cs.primary.withValues(alpha: 0.7)
                            : cs.onSurface.withValues(alpha: months[i].count > 0 ? 0.3 : 0.12),
                      ),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Row(children: [
          for (var i = 0; i < months.length; i++)
            Expanded(
              child: Text(DateFormat.MMM(locale).format(months[i].month),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: TextStyle(
                      color: i == months.length - 1
                          ? cs.primary.withValues(alpha: 0.8)
                          : cs.onSurface.withValues(alpha: 0.3),
                      fontSize: 9)),
            ),
        ]),
      ]),
    );
  }

  static String _sourceName(Object? bucket) => switch (bucket) {
        'android' => 'Android',
        'ios' => 'iOS',
        'watchos' => 'Apple Watch',
        'koreader' => 'KOReader',
        'kobo' => 'Kobo',
        _ => 'BookOrbit',
      };

  static IconData _sourceIcon(Object? bucket) => switch (bucket) {
        'android' => Icons.phone_android_rounded,
        'ios' => Icons.phone_iphone_rounded,
        'watchos' => Icons.watch_rounded,
        'koreader' || 'kobo' => Icons.chrome_reader_mode_rounded,
        _ => Icons.language_rounded,
      };

  Widget _sourcesCard(ColorScheme cs, TextTheme tt, AppLocalizations l, List<Map<String, dynamic>> sources) {
    // Fork: sort once while the chart animates.
    final sorted = _memo('sources', () => [...sources]..sort((a, b) => _safeNum(b['time']).compareTo(_safeNum(a['time']))));
    final total = sorted.fold(0.0, (a, s) => a + _safeNum(s['time']));
    final anim = _animValue.value;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: _cardDeco(cs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l.statsLast12Months,
            style: tt.labelSmall?.copyWith(color: cs.onSurface.withValues(alpha: 0.35))),
        for (final s in sorted) ...[
          const SizedBox(height: 10),
          Row(children: [
            Icon(_sourceIcon(s['bucket']), size: 16, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Text(_sourceName(s['bucket']),
                  style: tt.bodySmall?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w600)),
            ),
            Text(_formatDuration(_safeNum(s['time'])),
                style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: total > 0 ? _safeNum(s['time']) / total * anim : 0,
              minHeight: 6,
              backgroundColor: cs.onSurface.withValues(alpha: 0.06),
              valueColor: AlwaysStoppedAnimation(cs.primary.withValues(alpha: 0.6)),
            ),
          ),
        ],
      ]),
    );
  }

  List<Widget> _habitRows(ColorScheme cs, TextTheme tt, AppLocalizations l, Map<String, dynamic> bo) {
    num? n(String key) => bo[key] as num?;
    final session = switch (_media) {
      'listening' => n('medianListen'),
      'reading' => n('medianRead'),
      _ => n('medianSession'),
    };
    String percent(num v) => '${v.toStringAsFixed(v < 10 ? 1 : 0)}%';
    return [
      if (session != null && session > 0)
        _yirRow(cs, tt, Icons.timer_outlined, l.statsTypicalSession, _formatDuration(session.toDouble())),
      if (_media == 'all' && n('medianProgress') != null && n('medianProgress')! > 0)
        _yirRow(cs, tt, Icons.trending_up_rounded, l.statsProgressPerSession, percent(n('medianProgress')!)),
      if (n('medianDaysToFinish') != null)
        _yirRow(cs, tt, Icons.flag_outlined, l.statsTimeToFinish,
            l.statsDayCount(n('medianDaysToFinish')!.round())),
      if ((n('started') ?? 0) > 0) ...[
        _yirRow(cs, tt, Icons.play_arrow_rounded, l.statsBooksStarted, '${n('started')}'),
        if (n('inProgress') != null)
          _yirRow(cs, tt, Icons.auto_stories_outlined, l.statsBooksInProgress, '${n('inProgress')}'),
        if (n('meanProgress') != null)
          _yirRow(cs, tt, Icons.donut_large_rounded, l.statsAverageProgress, percent(n('meanProgress')!)),
      ],
    ];
  }

  // --- SECTION TITLE ---

  // Fork: Activity's heading, the title in the accent beside a hairline.
  Widget _sectionTitle(TextTheme tt, ColorScheme cs, String title) {
    return Row(children: [
      Text(title, style: tt.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
      const SizedBox(width: 10),
      Expanded(child: Container(height: 1, color: cs.onSurface.withValues(alpha: 0.1))),
    ]);
  }

  List<Widget> _yearReviewSection(ColorScheme cs, TextTheme tt) {
    final thisYear = DateTime.now().year;
    final years = [for (var y = thisYear; y >= thisYear - 6; y--) y];
    final header = Row(children: [
      Expanded(child: _sectionTitle(tt, cs, 'Year in Review')),
      Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<int>(
            value: _yirYear,
            isDense: true,
            borderRadius: BorderRadius.circular(12),
            style: tt.bodyMedium?.copyWith(color: cs.onSurface),
            items: [
              for (final y in years) DropdownMenuItem(value: y, child: Text('$y')),
            ],
            onChanged: (y) {
              if (y != null && y != _yirYear) _loadYearReview(y);
            },
          ),
        ),
      ),
    ]);

    final body = <Widget>[];
    final d = _yirData;
    // The server reports listening time in seconds (summed timeListening).
    final totalSeconds = (d?['totalListeningTime'] as num?)?.toDouble() ?? 0;
    final sessions = (d?['totalListeningSessions'] as num?)?.toInt() ?? 0;
    final finished = (d?['numBooksFinished'] as num?)?.toInt() ?? 0;
    final listened = (d?['numBooksListened'] as num?)?.toInt() ?? 0;

    if (_yirLoading) {
      body.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(child: AdaptiveSpinner()),
      ));
    } else if (d == null || (totalSeconds <= 0 && sessions == 0 && finished == 0)) {
      body.add(Container(
        width: double.infinity,
        decoration: _cardDeco(cs),
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        child: Text('Nothing listened in $_yirYear yet',
            textAlign: TextAlign.center,
            style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
      ));
    } else {
      final api = context.read<AuthProvider>().apiService;
      final coverIds =
          ((d['booksWithCovers'] as List?) ?? const []).whereType<String>().toList();
      if (api != null && coverIds.isNotEmpty) {
        body.add(SizedBox(
          height: 64,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: coverIds.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => ForkSmallCover(
              api: api,
              bookId: coverIds[i],
              width: 64,
              height: 64,
              radius: 6,
              fallbackIcon: null,
              background: cs.surfaceContainerHigh,
            ),
          ),
        ));
        body.add(const SizedBox(height: 14));
      }

      // BookOrbit sends reading time and active days in place of the books
      // listened, which it doesn't keep by year.
      final readSeconds = (d['bookOrbitReadingTime'] as num?)?.toDouble();
      final l = AppLocalizations.of(context)!;
      if (readSeconds != null) {
        body.add(Row(children: [
          Expanded(child: _statCard(tt, cs, Icons.headphones_rounded, _formatDuration(totalSeconds), 'Listened')),
          const SizedBox(width: 8),
          Expanded(child: _statCard(tt, cs, Icons.auto_stories_rounded, _formatDuration(readSeconds), l.statsYearRead)),
        ]));
        body.add(const SizedBox(height: 8));
        body.add(Row(children: [
          Expanded(child: _statCard(tt, cs, Icons.menu_book_rounded, '$finished', 'Books finished')),
          const SizedBox(width: 8),
          Expanded(child: _statCard(tt, cs, Icons.play_circle_outline_rounded, '$sessions', 'Sessions')),
        ]));
        body.add(const SizedBox(height: 8));
        body.add(Row(children: [
          Expanded(child: _statCard(tt, cs, Icons.calendar_today_rounded, '${(d['bookOrbitActiveDays'] as num?)?.toInt() ?? 0}', l.statsDaysActive)),
          const SizedBox(width: 8),
          const Expanded(child: SizedBox.shrink()),
        ]));
      } else {
        body.add(Row(children: [
          Expanded(child: _statCard(tt, cs, Icons.headphones_rounded, _formatDuration(totalSeconds), 'Listened')),
          const SizedBox(width: 8),
          Expanded(child: _statCard(tt, cs, Icons.menu_book_rounded, '$finished', 'Books finished')),
        ]));
        body.add(const SizedBox(height: 8));
        body.add(Row(children: [
          Expanded(child: _statCard(tt, cs, Icons.play_circle_outline_rounded, '$sessions', 'Sessions')),
          const SizedBox(width: 8),
          Expanded(child: _statCard(tt, cs, Icons.library_books_rounded, '$listened', 'Books listened')),
        ]));
      }
      body.add(const SizedBox(height: 14));

      final highlights = <Widget>[];
      final mm = d['mostListenedMonth'];
      if (mm is Map) {
        final name = _monthName((mm['month'] as num?)?.toInt());
        if (name.isNotEmpty) {
          highlights.add(_yirRow(cs, tt, Icons.calendar_month_rounded, 'Top month', name));
        }
      }
      final mn = d['mostListenedNarrator'];
      if (mn is Map && (mn['name']?.toString().isNotEmpty ?? false)) {
        highlights.add(_yirRow(cs, tt, Icons.record_voice_over_rounded,
            'Top narrator', mn['name'].toString()));
      }
      final lb = d['longestAudiobookFinished'];
      if (lb is Map && (lb['title']?.toString().isNotEmpty ?? false)) {
        highlights.add(_yirRow(cs, tt, Icons.straighten_rounded,
            'Longest finished', lb['title'].toString()));
      }
      if (highlights.isNotEmpty) {
        body.add(Container(
          decoration: _cardDeco(cs),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: highlights),
        ));
        body.add(const SizedBox(height: 14));
      }

      body.add(_yirTopList(cs, tt, 'Top authors', d['topAuthors'], 'name'));
      body.add(_yirTopList(cs, tt, 'Top genres', d['topGenres'], 'genre'));
    }

    return [header, const SizedBox(height: 10), ...body, const SizedBox(height: 28)];
  }

  Widget _yirRow(ColorScheme cs, TextTheme tt, IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: LayoutBuilder(builder: (context, c) => Row(children: [
        Icon(icon, size: 18, color: cs.onSurfaceVariant),
        const SizedBox(width: 12),
        // A long label gives way before it pushes the value off the card.
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: c.maxWidth * 0.55),
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodyMedium?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w600)),
        ),
      ])),
    );
  }

  Widget _yirTopList(ColorScheme cs, TextTheme tt, String title, dynamic raw, String labelKey) {
    final list = (raw as List?)?.whereType<Map>().toList() ?? [];
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle(tt, cs, title),
      const SizedBox(height: 8),
      // Fork: plain rows, as Activity lists them, not a card.
      Column(
        children: list.map((e) {
          final name = e[labelKey]?.toString() ?? '';
          final secs = (e['time'] as num?)?.toDouble() ?? 0;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              ),
              Text(_formatDuration(secs), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          );
        }).toList(),
      ),
      const SizedBox(height: 14),
    ]);
  }

  String _monthName(int? m) => (m != null && m >= 0 && m < 12) ? _monthNames[m] : '';

  // --- GOAL CARD ---

  Widget _timeGoalRow(ColorScheme cs, TextTheme tt, AppLocalizations l,
      String period, double elapsedSeconds, double ringSize, Color doneColor) {
    final targetSeconds = _goalMinutes[period]! * 60.0;
    final progress = targetSeconds > 0
        ? (elapsedSeconds / targetSeconds).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final reached = targetSeconds > 0 && elapsedSeconds >= targetSeconds;
    final label = switch (period) {
      'weekly' => l.statsWeeklyGoal,
      'monthly' => l.statsMonthlyGoal,
      _ => l.statsDailyGoal,
    };
    final big = ringSize >= 56;
    return Row(children: [
      SizedBox(
        width: ringSize,
        height: ringSize,
        child: Stack(alignment: Alignment.center, children: [
          SizedBox(
            width: ringSize,
            height: ringSize,
            child: CircularProgressIndicator(
              value: progress,
              strokeWidth: big ? 5 : 4,
              backgroundColor: cs.onSurface.withValues(alpha: 0.08),
              valueColor: AlwaysStoppedAnimation(reached ? doneColor : cs.primary),
            ),
          ),
          if (reached)
            Icon(Icons.check_rounded, color: doneColor, size: ringSize * 0.43)
          else
            Text('${(progress * 100).round()}%',
                style: (big ? tt.labelMedium : tt.labelSmall)
                    ?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface)),
        ]),
      ),
      const SizedBox(width: 16),
      Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: tt.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface)),
        const SizedBox(height: 2),
        Text(
          l.statsGoalProgress(
              _formatDuration(elapsedSeconds), _formatDuration(targetSeconds)),
          style:
              tt.bodySmall?.copyWith(color: reached ? doneColor : cs.onSurfaceVariant),
        ),
      ])),
    ]);
  }

  Widget _goalCard(ColorScheme cs, TextTheme tt, AppLocalizations l,
      double today, double thisWeek, double thisMonth) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final doneColor = isDark ? Colors.greenAccent[400]! : Colors.green.shade700;
    // Fork: the book challenge wears the accent, done or not.
    final bookColor = cs.primary;

    // Absorb's own book goal, or the yearly goal set in BookOrbit.
    final bookGoal = _bookGoalOrServer;
    final hasBookGoal = bookGoal > 0;

    final elapsed = {'daily': today, 'weekly': thisWeek, 'monthly': thisMonth};
    final activeGoals = [
      for (final p in PlayerSettings.statsGoalPeriods)
        if (_goalMinutes[p]! > 0) p
    ];
    // Shrink the ring once more than one goal is on, so three still sit
    // comfortably in the card.
    final ringSize = activeGoals.length > 1 ? 44.0 : 56.0;

    final bookReached = hasBookGoal && _booksFinishedThisYear >= bookGoal;
    final now = DateTime.now();
    final dayOfYear = now.difference(DateTime(now.year, 1, 1)).inDays + 1;
    final daysInYear =
        DateTime(now.year, 12, 31).difference(DateTime(now.year, 1, 1)).inDays + 1;
    final projectedBooks = (_booksFinishedThisYear * daysInYear / dayOfYear).round();
    final onTrack = projectedBooks >= bookGoal;

    return Padding(
      // Fork: no card.
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(children: [
        for (var i = 0; i < activeGoals.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _timeGoalRow(cs, tt, l, activeGoals[i], elapsed[activeGoals[i]]!,
              ringSize, doneColor),
        ],
        if (activeGoals.isNotEmpty && hasBookGoal) const SizedBox(height: 16),
        if (hasBookGoal)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                  child: Text(l.statsBookChallengeTitle,
                      style: tt.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface))),
              if (bookReached) ...[
                Icon(Icons.check_circle_outline_rounded, size: 15, color: bookColor),
                const SizedBox(width: 4),
                Text('Goal met', style: tt.bodySmall?.copyWith(color: bookColor, fontWeight: FontWeight.w600)),
                Text(' · ', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
              Text(
                bookReached
                    ? '$_booksFinishedThisYear of $bookGoal'
                    : l.statsBookChallengeProgress(_booksFinishedThisYear, bookGoal),
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
            const SizedBox(height: 10),
            ForkGoalBar(done: _booksFinishedThisYear, goal: bookGoal, color: bookColor),
            if (!bookReached) ...[
              const SizedBox(height: 6),
              Row(children: [
                Icon(
                    onTrack
                        ? Icons.trending_up_rounded
                        : Icons.trending_down_rounded,
                    size: 13,
                    color: onTrack ? doneColor : Colors.orange),
                const SizedBox(width: 4),
                Text(l.statsOnPaceFor(projectedBooks),
                    style: tt.labelSmall?.copyWith(
                        color: onTrack ? doneColor : Colors.orange)),
              ]),
            ],
          ]),
      ]),
    );
  }

  // --- HERO STAT ---

  Widget _heroStat(TextTheme tt, ColorScheme cs, AppLocalizations l, double totalSeconds,
      {bool bookOrbit = false}) {
    final label = !bookOrbit
        ? l.statsTotalListeningTime
        : switch (_media) {
            'listening' => l.statsTotalListeningTime,
            'reading' => l.statsTotalReadingTime,
            _ => l.statsTotalTime,
          };
    final hours = (totalSeconds / 3600).floor();
    final minutes = ((totalSeconds % 3600) / 60).floor();
    final anim = _animValue.value;

    // Fork: no card; small units, as the Activity day summary has them, and
    // one quiet caption.
    final caption = switch (label) {
      _ when label == l.statsTotalReadingTime => 'Total reading',
      _ when label == l.statsTotalListeningTime => 'Total listening',
      _ => 'Total time',
    };
    final days = totalSeconds / 86400;
    final span = days >= 1 ? '${days.toStringAsFixed(1)} days' : '${(totalSeconds / 3600).toStringAsFixed(1)} hours';
    final big = tt.displayLarge?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface, fontSize: 52, height: 1);
    final unit = tt.titleLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text('${(hours * anim).round()}', style: big),
            const SizedBox(width: 2),
            Text(l.statsHoursUnit, style: unit),
            const SizedBox(width: 10),
            Text('${(minutes * anim).round()}', style: big),
            const SizedBox(width: 2),
            Text(l.statsMinutesUnit, style: unit),
          ],
        ),
        const SizedBox(height: 8),
        Text('$caption · $span', style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }

  // --- ACCENT STAT CARD ---

  Future<void> _confirmResetTimeSaved() async {
    final l = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.statsTimeSavedReset),
        content: Text(l.statsTimeSavedResetConfirm),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.reset)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await PlayerSettings.resetStatsTimeSaved();
    if (!mounted) return;
    setState(() {
      _timeSavedSeconds = 0;
      _timeSavedSince = null;
    });
    showOverlayToast(context, l.statsTimeSavedResetDone, icon: Icons.restart_alt_rounded);
  }

  Widget _statCard(TextTheme tt, ColorScheme cs, IconData icon,
      String value, String label,
      {VoidCallback? onTap, String? subtitle, Widget? trailing}) {
    final isTappable = onTap != null;
    final card = Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: cs.onSurface.withValues(alpha: 0.06)),
      ),
      child: Row(children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: cs.onSurfaceVariant, size: 18),
        ),
        const SizedBox(width: 12),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value,
              style: tt.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700, color: cs.onSurface, height: 1)),
          const SizedBox(height: 2),
          Text(label,
              style: tt.labelSmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.35), fontSize: 11)),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle,
                style: tt.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant, fontSize: 11)),
          ],
        ])),
        if (trailing != null) trailing,
        if (isTappable)
          Icon(Icons.chevron_right_rounded,
              size: 20, color: cs.onSurfaceVariant),
      ]),
    );
    if (!isTappable) return card;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: card,
      ),
    );
  }

  // --- PERIOD CARD ---

  Widget _periodCard(
      TextTheme tt, ColorScheme cs, String label, double seconds) {
    return Column(children: [
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(_formatDuration(seconds),
            style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface, height: 1.1)),
      ),
      const SizedBox(height: 2),
      Text(label, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
    ]);
  }

  // --- BAR CHART (7 days) ---

  Widget _barChart(List<_DayData> data, ColorScheme cs, TextTheme tt,
      {bool dense = false}) {
    final maxVal =
        data.map((d) => d.seconds).fold(0.0, (a, b) => a > b ? a : b);
    final barMax = maxVal > 0 ? maxVal : 1.0;
    final anim = _animValue.value;

    return Container(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(10), // Fork: less rounded
        border: Border.all(color: cs.onSurface.withValues(alpha: 0.05)),
      ),
      child: Column(children: [
        SizedBox(
          height: 120,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: data.map((d) {
              final ratio = (d.seconds / barMax * anim).clamp(0.0, 1.0);
              final isToday = d.fullLabel == _dateKey(DateTime.now());
              final isSelected =
                  _selectedSection == 'chart' && d.fullLabel == _selectedDayKey;
              return Expanded(
                  child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _selectDay('chart', d.fullLabel, d.seconds),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: dense ? 1 : 3),
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if ((!dense || isSelected) && d.seconds > 0)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(_shortDuration(d.seconds),
                                  style: TextStyle(
                                      color: isSelected
                                          ? cs.primary
                                          : cs.onSurfaceVariant, // Fork: readable
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600))),
                        Container(
                          height: max(ratio * 80, d.seconds > 0 ? 4 : 2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(dense ? 2 : 5),
                            color: isSelected
                                ? cs.primary
                                : isToday
                                    ? cs.primary.withValues(alpha: 0.7)
                                    : cs.onSurface.withValues(alpha: 0.12),
                          ),
                        ),
                      ]),
                ),
              ));
            }).toList(),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          for (var i = 0; i < data.length; i++)
            Expanded(
                child: Text(
                    dense ? (i % 5 == 0 ? data[i].label : '') : data[i].label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: data[i].fullLabel == _dateKey(DateTime.now())
                          ? cs.primary.withValues(alpha: 0.8)
                          : cs.onSurfaceVariant, // Fork: readable
                      fontSize: 11,
                      fontWeight: data[i].fullLabel == _dateKey(DateTime.now())
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ))),
        ]),
      ]),
    );
  }

  // --- TOP ITEMS ---

  List<_TopItem> _topItems() {
    // Prefer the server's all-time per-item totals from /me/listening-stats,
    // which sum every session. The _sessions list below is only the paginated
    // recently-loaded page, so aggregating it under-counts older books and
    // makes "Most listened" look wrong.
    final serverItems = _stats?['items'];
    if (serverItems is Map && serverItems.isNotEmpty) {
      final items = <_TopItem>[];
      for (final MapEntry(key: id, value: v) in serverItems.entries) {
        if (v is! Map) continue;
        final meta = v['mediaMetadata'] as Map<String, dynamic>?;
        final title = meta?['title'] as String? ?? '';
        if (title.isEmpty) continue;
        items.add(_TopItem(
          title: title,
          author: meta?['authorName'] as String? ?? '',
          totalSeconds: _safeNum(v['timeListening']),
          sessionCount: 0, // server totals don't carry a session count
          itemId: '$id',
        ));
      }
      items.sort((a, b) => b.totalSeconds.compareTo(a.totalSeconds));
      return items.take(5).toList();
    }

    // Fallback (no stats loaded yet / offline): aggregate whatever sessions
    // are currently loaded.
    final Map<String, _TopItem> byTitle = {};
    for (final s in _sessions) {
      if (s is! Map<String, dynamic>) continue;
      final rawTitle = s['displayTitle'] as String?;
      final meta = s['mediaMetadata'] as Map<String, dynamic>?;
      final title = (rawTitle != null && !_looksLikeId(rawTitle))
          ? rawTitle
          : meta?['title'] as String? ?? '';
      if (title.isEmpty) continue;
      final rawAuthor = s['displayAuthor'] as String?;
      final author = (rawAuthor != null && !_looksLikeId(rawAuthor))
          ? rawAuthor
          : meta?['authorName'] as String? ?? '';
      final duration = _safeNum(s['timeListening']);
      final existing = byTitle[title];
      if (existing != null) {
        existing.totalSeconds += duration;
        existing.sessionCount++;
      } else {
        byTitle[title] = _TopItem(
            title: title,
            author: author,
            totalSeconds: duration,
            sessionCount: 1,
            itemId: s['libraryItemId'] as String?);
      }
    }
    final items = byTitle.values.toList()
      ..sort((a, b) => b.totalSeconds.compareTo(a.totalSeconds));
    return items.take(5).toList();
  }

  Widget _topItemCard(TextTheme tt, ColorScheme cs, AppLocalizations l, _TopItem item) {
    // Fork: drawn like Activity's book rows: cover, title, a facts line and
    // a chevron, opening the book.
    final api = context.read<AuthProvider>().apiService;
    final id = item.itemId;
    final facts = [
      if (item.author.isNotEmpty) item.author,
      _formatDuration(item.totalSeconds),
      if (item.sessionCount > 0)
        item.sessionCount == 1
            ? l.statsScreenSessionCountOne(item.sessionCount)
            : l.statsScreenSessionCountOther(item.sessionCount),
    ].join(' · ');
    return InkWell(
      onTap: id == null ? null : () => showBookDetailSheet(context, id),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          // Fork: shares Activity's decoded cover cache.
          ForkSmallCover(api: api, bookId: id, width: 44, height: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              Text(facts,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          if (id != null) Icon(Icons.chevron_right_rounded, size: 20, color: cs.onSurfaceVariant),
        ]),
      ),
    );
  }

  // --- SESSIONS ---

  // Fork: build one visible session at a time.
  Widget _buildSession(dynamic s) {
    if (s is! Map<String, dynamic>) return const SizedBox.shrink();
    // Fork: Activity-style rows with the book's cover, no card.
    return ForkStatsSessionRow(
      api: context.read<AuthProvider>().apiService,
      session: s,
      title: _forkSessionTitle(s),
      author: _forkSessionAuthor(s),
      facts: _forkSessionFacts(s),
      onTap: () => _showSessionDetails(s),
    );
  }

  String _forkSessionTitle(Map<String, dynamic> s) {
    final raw = s['displayTitle'] as String?;
    if (raw != null && !_looksLikeId(raw)) return raw;
    return (s['mediaMetadata'] as Map<String, dynamic>?)?['title'] as String? ??
        AppLocalizations.of(context)!.unknown;
  }

  String _forkSessionAuthor(Map<String, dynamic> s) {
    final raw = s['displayAuthor'] as String?;
    if (raw != null && !_looksLikeId(raw)) return raw;
    return (s['mediaMetadata'] as Map<String, dynamic>?)?['authorName'] as String? ?? '';
  }

  String _forkSessionFacts(Map<String, dynamic> s) {
    final l = AppLocalizations.of(context)!;
    final seconds = s['timeListening'] is num ? (s['timeListening'] as num).toDouble() : 0.0;
    final at = s['updatedAt'] is num ? DateTime.fromMillisecondsSinceEpoch((s['updatedAt'] as num).toInt()) : null;
    String? when;
    if (at != null) {
      final ago = DateTime.now().difference(at);
      when = ago.inMinutes < 60
          ? l.minutesAgo(ago.inMinutes)
          : ago.inHours < 24
              ? l.hoursAgo(ago.inHours)
              : ago.inDays < 7
                  ? l.daysAgo(ago.inDays)
                  : DateFormat.MMMd().format(at);
    }
    return [?when, _formatDuration(seconds)].join(' · ');
  }

  Future<List<Map<String, dynamic>>> _loadSessionsForDay(DateTime day) async {
    final api = context.read<AuthProvider>().apiService;
    if (api == null) return const [];
    final byDay = await api.getListeningSessionsForDay(day);
    if (byDay != null) return byDay;

    const pageSize = 100;
    final target = DateTime(day.year, day.month, day.day);
    final sessions = <Map<String, dynamic>>[];
    var page = 0;

    while (page < 200) {
      final data = await api.getListeningSessions(
        page: page,
        itemsPerPage: pageSize,
      );
      if (data == null) throw StateError('Could not load listening sessions');
      final batch = (data['sessions'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (batch.isEmpty) break;

      sessions.addAll(
        batch.where((session) => listeningSessionMatchesDate(session, target)),
      );

      final oldestDay = listeningSessionDateOf(batch.last);
      if (oldestDay != null) {
        final oldest = DateTime(
          oldestDay.year,
          oldestDay.month,
          oldestDay.day,
        );
        if (oldest.isBefore(target)) break;
      }

      final total = (data['total'] as num?)?.toInt();
      if (batch.length < pageSize ||
          (total != null && (page + 1) * pageSize >= total)) {
        break;
      }
      page++;
    }

    sessions.sort((a, b) {
      final aTime = (a['updatedAt'] as num?)?.toInt() ?? 0;
      final bTime = (b['updatedAt'] as num?)?.toInt() ?? 0;
      return bTime.compareTo(aTime);
    });
    return sessions;
  }

  Future<void> _showDaySessions(DateTime day) async {
    if (context.read<AuthProvider>().isBookOrbit) {
      if (await forkOpenHistoryDay(context, day, stats: _stats) && mounted) await _loadStats();
      return;
    }
    final changed = await showAdaptiveActionMenu<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      desktopWidth: 520,
      desktopScrollWrap: false,
      builder: (_) => DaySessionsSheet(
        initialDate: day,
        loadSessions: _loadSessionsForDay,
        onSessionTap: (session) => _showSessionDetails(
          session,
          refreshStats: false,
        ),
      ),
    );
    if (changed == true && mounted) {
      setState(() => _isLoading = true);
      await _loadStats();
    }
  }

  Future<bool> _showSessionDetails(
    Map<String, dynamic> s, {
    bool refreshStats = true,
  }) async {
    final changed = await showAdaptiveActionMenu<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      desktopWidth: 520,
      desktopScrollWrap: false,
      builder: (_) => SessionDetailsSheet(session: s),
    );
    if (changed == true && mounted && refreshStats) {
      setState(() => _isLoading = true);
      await _loadStats();
    }
    return changed == true;
  }

  // --- HELPERS ---

  static double _safeNum(dynamic val) => val is num ? val.toDouble() : 0;

  static final _idPattern = RegExp(
    r'^([a-z]{2,4}_)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  static bool _looksLikeId(String v) => _idPattern.hasMatch(v);

  Map<String, dynamic> _extractDailyMap(Map<String, dynamic> stats) {
    for (final key in ['dayListeningMap', 'days']) {
      final val = stats[key];
      if (val is Map<String, dynamic>) return val;
    }
    return {};
  }

  double _todaySeconds(Map<String, dynamic> dailyMap) =>
      _daySeconds(dailyMap, _dateKey(DateTime.now()));

  /// The start of the week through today, so the total resets on the chosen
  /// day instead of sliding. Days are built from year/month/day rather than by
  /// subtracting Durations, or a DST change would repeat or skip a date key.
  double _weekSeconds(Map<String, dynamic> dailyMap) {
    final now = DateTime.now();
    // DateTime.weekday is 1=Mon..7=Sun; %7 puts it in the 0=Sun..6=Sat space
    // the week-start setting uses.
    final daysIn = (now.weekday % 7 - _weekStart + 7) % 7;
    double total = 0;
    for (int i = daysIn; i >= 0; i--) {
      total += _daySeconds(
          dailyMap, _dateKey(DateTime(now.year, now.month, now.day - i)));
    }
    return total;
  }

  double _monthSeconds(Map<String, dynamic> dailyMap) {
    final now = DateTime.now();
    double total = 0;
    for (int i = 0; i < 30; i++) {
      total += _daySeconds(dailyMap, _dateKey(now.subtract(Duration(days: i))));
    }
    return total;
  }

  double _daySeconds(Map<String, dynamic> map, String key) {
    final val = map[key];
    if (val is num) return val.toDouble();
    if (val is Map) {
      final t = _safeNum(val['timeListening']);
      return t > 0 ? t : _safeNum(val['totalTime']);
    }
    return 0;
  }

  int _currentStreak(Map<String, dynamic> dailyMap) {
    int streak = 0;
    final now = DateTime.now();
    int startOffset = _daySeconds(dailyMap, _dateKey(now)) > 0 ? 0 : 1;
    for (int i = startOffset; i < 365; i++) {
      if (_daySeconds(dailyMap, _dateKey(DateTime(now.year, now.month, now.day - i))) > // Fork: calendar days, not 24h steps
          0) {
        streak++;
      } else {
        break;
      }
    }
    return streak;
  }

  int _longestStreak(Map<String, dynamic> dailyMap) {
    int longest = 0, current = 0;
    final keys = dailyMap.keys.toList()..sort();
    DateTime? lastDate;
    for (final key in keys) {
      if (_daySeconds(dailyMap, key) <= 0) continue;
      final date = DateTime.tryParse('${key}T00:00:00Z'); // Fork: UTC, so a 23h DST day still counts as one
      if (date == null) continue;
      if (lastDate != null && date.difference(lastDate).inDays == 1) {
        current++;
      } else {
        current = 1;
      }
      longest = max(longest, current);
      lastDate = date;
    }
    return longest;
  }

  int _activeDayCount(Map<String, dynamic> dailyMap) {
    int count = 0;
    for (final key in dailyMap.keys) {
      if (_daySeconds(dailyMap, key) > 0) count++;
    }
    return count;
  }

  double _averageDailySeconds(Map<String, dynamic> dailyMap) {
    // Average over the last 30 days
    final now = DateTime.now();
    double total = 0;
    int daysWithData = 0;
    for (int i = 0; i < 30; i++) {
      final s =
          _daySeconds(dailyMap, _dateKey(now.subtract(Duration(days: i))));
      if (s > 0) {
        total += s;
        daysWithData++;
      }
    }
    return daysWithData > 0 ? total / daysWithData : 0;
  }

  List<_DayData> _lastNDays(Map<String, dynamic> dailyMap, int n) {
    final l = AppLocalizations.of(context)!;
    final now = DateTime.now();
    return List.generate(n, (i) {
      final date = now.subtract(Duration(days: n - 1 - i));
      return _DayData(
        label: n <= 7 ? _dayLabel(date, l) : '${date.day}',
        fullLabel: _dateKey(date),
        seconds: _daySeconds(dailyMap, _dateKey(date)),
      );
    });
  }

  String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _dayLabel(DateTime d, AppLocalizations l) {
    switch (d.weekday) {
      case 1: return l.statsScreenDayMon;
      case 2: return l.statsScreenDayTue;
      case 3: return l.statsScreenDayWed;
      case 4: return l.statsScreenDayThu;
      case 5: return l.statsScreenDayFri;
      case 6: return l.statsScreenDaySat;
      case 7: return l.statsScreenDaySun;
    }
    return '';
  }

  String _formatDuration(double seconds) {
    final l = AppLocalizations.of(context)!;
    final h = (seconds / 3600).floor();
    final m = ((seconds % 3600) / 60).floor();
    if (h > 0) return l.statsScreenDurationHm(h, m);
    if (m > 0) return l.statsScreenDurationM(m);
    if (seconds > 0) return l.statsScreenDurationLessThanMin;
    return l.statsScreenDurationZero;
  }

  String _shortDuration(double seconds) {
    final l = AppLocalizations.of(context)!;
    final h = (seconds / 3600).floor();
    final m = ((seconds % 3600) / 60).floor();
    if (h > 0) return l.statsScreenDurationShortH(h);
    return l.statsScreenDurationShortM(m);
  }

}

class _DayData {
  final String label;
  final String fullLabel;
  final double seconds;
  const _DayData(
      {required this.label, required this.fullLabel, required this.seconds});
}

class _TopItem {
  final String title;
  final String author;
  double totalSeconds;
  int sessionCount;
  final String? itemId; // Fork: for the cover and opening the book
  _TopItem(
      {required this.title,
      required this.author,
      required this.totalSeconds,
      required this.sessionCount,
      this.itemId});
}
