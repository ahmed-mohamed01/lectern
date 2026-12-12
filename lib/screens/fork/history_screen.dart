import 'dart:async';

import 'package:flutter/material.dart';
import '../../widgets/fork/theme/format_chip.dart';

import '../../widgets/fork/mini_player.dart' show ForkOverCard, forkCardRoom, forkSwitcherInset, forkTabsRoom;
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/api_service.dart';
import '../../services/fork/history_model.dart';
import '../../services/fork/open_routes_model.dart';
import '../../widgets/absorb_page_header.dart';
import '../../widgets/book_detail_sheet.dart';
import '../../widgets/fork/load_failed.dart';
import '../../widgets/fork/segmented.dart';
import '../../widgets/fork/small_cover.dart';
import '../../widgets/overlay_toast.dart';
import '../../widgets/fork/stats_media_pill.dart';
import '../reading_log_screen.dart';
import '../stats_screen.dart';
import '../../widgets/expressive.dart';

// Fork-owned: the Stats tab's Activity view on BookOrbit, after its web and
// iOS apps. A week (or month) of days; the selected day's sessions on a
// timeline below it; then the books finished and read that week or month.
// A finished read opens its details. The Stats heatmap opens a day as a panel.

BookOrbitApiService? _bookOrbit(BuildContext context) {
  final api = context.read<AuthProvider>().apiService;
  return api is BookOrbitApiService ? api : null;
}

/// Waits briefly for the covers a screen opens on. Slow ones keep their frame.
/// [ebookIds] are drawn with the ebook's own cover.
Future<void> _readyCovers(
  BuildContext context,
  BookOrbitApiService api,
  Iterable<String> bookIds,
  double width, {
  Iterable<String> ebookIds = const [],
  int limit = 10,
}) async {
  final waits = [
    for (final id in bookIds.toSet().take(limit))
      if (context.mounted) precacheImage(forkSmallCoverImage(api, id, width), context, onError: (_, _) {}),
    for (final id in ebookIds.toSet().take(10))
      if (context.mounted) precacheImage(forkSmallCoverImage(api, id, _kEbookRowWidth, slot: 'ebook'), context, onError: (_, _) {}),
  ];
  await Future.wait(waits).timeout(const Duration(milliseconds: 1500), onTimeout: () => const []);
}

/// A session row's ebook cover width. `_readyCovers` warms the same size, as
/// the decoded size is part of the image cache key.
const _kEbookRowWidth = 31.0;

/// A session row's cover: an ebook's own cover, portrait, centred where a
/// square audiobook cover goes, so rows keep one height.
Widget _sessionCover(BookOrbitApiService api, String bookId, bool listening) => listening
    ? ForkSmallCover(api: api, bookId: bookId, width: 44, height: 44)
    : SizedBox(
        width: 44,
        child: Center(
          child: ForkSmallCover(api: api, bookId: bookId, width: _kEbookRowWidth, height: 44, slot: 'ebook'),
        ),
      );

const _kLoadFailed = "Couldn't load your history.";

String? _bookIdOf(ForkHistoryRead read) => read.bookId == null ? null : '${read.bookId}';

/// What the Stats tab shows on BookOrbit.
enum ForkStatsPane { activity, stats, awards }

/// The Stats tab's pane: Activity until another is picked. Kept while the app runs.
final forkStatsPane = ValueNotifier<ForkStatsPane>(ForkStatsPane.activity);

// Counts day refreshes so Stats can catch up when selected.
int forkActivityLiveRevision = 0;

/// Activity | Stats | Awards, on BookOrbit above the Stats screen's content.
/// The back button a pushed Stats page shows above its header, placed as
/// upstream's Stats pane places it.
Widget forkStatsBackButton() => Align(
      alignment: Alignment.centerLeft,
      child: Transform.translate(offset: const Offset(-12, 0), child: const BackButton()),
    );

class ForkStatsTabs extends StatelessWidget {
  const ForkStatsTabs({super.key, this.onChanged});

  /// Called after a tap changes the pane. The Stats screen listens to
  /// [forkStatsPane] itself.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: ForkSegmented<ForkStatsPane>(
      segments: const [
        ForkSegment(ForkStatsPane.activity, 'Activity', icon: Icons.calendar_month_rounded),
        ForkSegment(ForkStatsPane.stats, 'Stats', icon: Icons.insights_rounded),
        ForkSegment(ForkStatsPane.awards, 'Awards', icon: Icons.emoji_events_rounded),
      ],
      selected: forkStatsPane.value,
      onChanged: (pane) {
        forkStatsPane.value = pane;
        onChanged?.call();
      },
    ),
  );
}

/// What Activity shows: one day, a week, a month or a year.
enum ForkActivityMode {
  day('Today'),
  week('Week'),
  month('Month'),
  year('Year');

  const ForkActivityMode(this.label);
  final String label;
}

typedef _YearData = ({ForkHistoryYearSummary summary, List<ForkHistoryRead> reads});

/// What Activity showed, kept while the app runs, so it comes back as it was
/// when the Stats screen rebuilds it (a reload or a pull to refresh).
class _ActivityMemory {
  String? day;
  ForkActivityMode mode = ForkActivityMode.day;
  _DayData? shownDay;
  List<_DayData>? weekDays;
  _YearData? year;
  ForkHistoryPeriod? period;
  ForkYearSort sort = ForkYearSort.newest;
  ForkYearFilter filter = ForkYearFilter.all;
  DateTime? lastLive;
  DateTime? lastStatsLive;
}

_ActivityMemory _activityMemory = _ActivityMemory();
Object? _activityMemoryOwner;

/// The Activity view: its page header and [tabs], then a day, a week, a month
/// or a year, picked in a pill floating at the bottom. [stats] are the Stats
/// screen's numbers, which shade the days.
class ForkActivityView extends StatefulWidget {
  const ForkActivityView({super.key, required this.stats, required this.tabs, this.onChanged, this.pushed = false});

  final Map<String, dynamic> stats;
  final Widget tabs;

  /// Stats was pushed as its own page, so it shows a back button.
  final bool pushed;

  /// Called when a session was changed, so the Stats numbers reload.
  final VoidCallback? onChanged;

  @override
  State<ForkActivityView> createState() => _ForkActivityViewState();
}

class _ForkActivityViewState extends State<ForkActivityView> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  BookOrbitApiService? _api;
  late final _ActivityMemory _memory;
  String get _today => forkDayKey(DateTime.now());

  /// Reloads today every minute while it's on screen, since reading in the
  /// app logs its time every minute.
  Timer? _liveTimer;
  bool _visible = false;
  bool _resumed = true;
  bool _liveLoading = false;

  /// What's on screen. Another is loaded behind it and they change together
  /// once it's in, so nothing on the page arrives late.
  late String _day;
  late ForkActivityMode _mode;
  _DayData? _shownDay;
  List<_DayData>? _weekDays;
  _YearData? _year;
  ForkHistoryPeriod? _period;
  late ForkYearSort _sort;
  late ForkYearFilter _filter;

  /// The day being loaded.
  String? _goingDay;

  bool _failed = false;
  bool _started = false;

  /// Counts loads, so only the newest one lands.
  int _load = 0;

  @override
  void initState() {
    super.initState();
    _api = _bookOrbit(context);
    // One memory per signed-in server, so another account starts fresh.
    if (!identical(_activityMemoryOwner, _api)) {
      _activityMemory = _ActivityMemory();
      _activityMemoryOwner = _api;
    }
    _memory = _activityMemory;
    _day = _memory.day ?? _today;
    _mode = _memory.mode;
    _shownDay = _memory.shownDay;
    _weekDays = _memory.weekDays;
    _year = _memory.year;
    _period = _memory.period;
    _sort = _memory.sort;
    _filter = _memory.filter;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The app shell turns tickers off for tabs not on screen.
    final visible = TickerMode.of(context);
    final cameBack = visible && !_visible && _started;
    _visible = visible;
    _syncLive();
    if (cameBack) unawaited(_live(withStats: true));
    if (_started) return;
    _started = true;
    unawaited(_select(_day, _mode, refresh: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    _resumed = resumed;
    _syncLive();
    if (resumed && _visible) unawaited(_live(withStats: true));
  }

  void _syncLive() {
    if (_visible && _resumed) {
      _liveTimer ??= Timer.periodic(const Duration(minutes: 1), (_) => unawaited(_live()));
    } else {
      _liveTimer?.cancel();
      _liveTimer = null;
    }
  }

  /// Reloads what's shown when it holds today, without the loading bar.
  /// [withStats] also reloads the Stats numbers that shade the calendar.
  /// A year changes too slowly to be worth it.
  Future<void> _live({bool withStats = false}) async {
    final api = _api;
    if (api == null || !mounted || _goingDay != null || _liveLoading || _mode == ForkActivityMode.year) return;
    final now = DateTime.now();
    if (withStats && _memory.lastLive != null && now.difference(_memory.lastLive!) < const Duration(minutes: 1)) return;
    final today = _today;
    final range = _rangeOf(_day, _mode);
    if (today.compareTo(range.from) < 0 || today.compareTo(range.to) > 0) return;
    _liveLoading = true;
    _memory.lastLive = now;
    try {
      await api.forkHistoryForgetToday(today);
      forkActivityLiveRevision++;
      if (!mounted || _goingDay != null) return;
      if (withStats &&
          (_memory.lastStatsLive == null || now.difference(_memory.lastStatsLive!) >= const Duration(minutes: 5))) {
        _memory.lastStatsLive = now;
        await api.forkHistoryForgetStats();
        if (!mounted) return;
        widget.onChanged?.call();
      }
      // Only today was forgotten, so the stretch reads its other days from cache.
      await _select(_day, _mode, refresh: true, quiet: true);
    } finally {
      _liveLoading = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _liveTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  int get _firstWeekday => MaterialLocalizations.of(context).firstDayOfWeekIndex;

  ({String from, String to}) _rangeOf(String day, ForkActivityMode mode) {
    switch (mode) {
      case ForkActivityMode.month:
        return forkHistoryMonthRange(day);
      case ForkActivityMode.year:
        return (from: '${day.substring(0, 4)}-01-01', to: '${day.substring(0, 4)}-12-31');
      case ForkActivityMode.day:
      case ForkActivityMode.week:
        final week = forkHistoryWeekDays(day, _firstWeekday);
        return (from: week.first, to: week.last);
    }
  }

  /// Shows [day] as [mode]. A day also loads its week, for the calendar's
  /// dots; a stretch reloads only when it changes, or on [refresh].
  /// A [quiet] load shows no loading bar and keeps a failure to itself.
  Future<void> _select(String day, ForkActivityMode mode, {bool refresh = false, bool quiet = false}) async {
    final api = _api;
    if (api == null || !mounted) return;
    final at = ++_load;
    if (!quiet) setState(() => _goingDay = day);
    try {
      if (mode == ForkActivityMode.year) {
        final year = await api.forkHistoryYear(int.parse(day.substring(0, 4)));
        if (mounted) {
          // The covers the first screen shows, in the order it shows them.
          final g = _yearGrid();
          final first = forkHistoryYearReads(year.reads, _sort, _filter).take(g.perRow * 3);
          await _readyCovers(context, api, first.map(_bookIdOf).nonNulls, g.size, limit: g.perRow * 3);
        }
        if (!mounted || at != _load) return;
        setState(() {
          _day = day;
          _mode = mode;
          _year = year;
          _goingDay = null;
          _failed = false;
          _remember();
        });
        return;
      }

      final range = _rangeOf(day, mode);
      final kept = _period;
      final same = !refresh && kept != null && kept.from == range.from && kept.to == range.to;
      final dayLoad = mode == ForkActivityMode.day
          ? _loadDay(context, api, day, known: same ? kept.finished : null, stats: widget.stats)
          : null;
      final weekLoad = mode == ForkActivityMode.week
          ? Future.wait([
              for (final d in forkHistoryWeekDays(day, _firstWeekday).reversed)
                if (d.compareTo(_today) <= 0) _loadDay(context, api, d, stats: widget.stats),
            ])
          : null;
      // Awaited below; a failure meanwhile isn't an unhandled error.
      dayLoad?.ignore();
      weekLoad?.ignore();
      final period = same ? kept : await api.forkHistoryPeriod(range.from, range.to, today: _today);
      if (!same && mounted) {
        await _readyCovers(context, api, [
          ...period.finished.map(_bookIdOf).nonNulls,
          ...period.reading.map((b) => b.bookId),
        ], 44);
      }
      final shown = await dayLoad;
      final week = await weekLoad;
      if (!mounted || at != _load) return;
      setState(() {
        _day = day;
        _mode = mode;
        if (shown != null) _shownDay = shown;
        if (week != null) _weekDays = week;
        _period = period;
        _goingDay = null;
        _failed = false;
        _remember();
      });
      if (!quiet && mode == ForkActivityMode.day) unawaited(_readyWeek(day));
    } catch (e) {
      debugPrint('[BookOrbit] Activity: $day failed: $e');
      if (!mounted || at != _load || quiet) return;
      setState(() {
        _goingDay = null;
        // With something already on screen, keep it and say so instead.
        _failed = !_has(_mode);
      });
      if (!_failed) {
        showOverlayToast(context, "Couldn't load that.");
      }
    }
  }

  /// Whether what [mode] draws has loaded.
  bool _has(ForkActivityMode mode) => switch (mode) {
    ForkActivityMode.day => _shownDay != null && _period != null,
    ForkActivityMode.week => _weekDays != null && _period != null,
    ForkActivityMode.month => _period != null,
    ForkActivityMode.year => _year != null,
  };

  int _readying = 0;

  /// Loads the other days of [day]'s week, nearest first, one at a time, so
  /// tapping one shows it at once. A newer pick stops the walk.
  Future<void> _readyWeek(String day) async {
    final api = _api;
    if (api == null) return;
    final at = ++_readying;
    int away(String d) => forkHistoryDate(d).difference(forkHistoryDate(day)).inDays.abs();
    final days = [
      for (final d in forkHistoryWeekDays(day, _firstWeekday))
        if (d != day && d.compareTo(_today) <= 0) d,
    ]..sort((a, b) => away(a).compareTo(away(b)));
    for (final d in days) {
      if (!mounted || at != _readying) return;
      try {
        await _loadDay(context, api, d, stats: widget.stats);
      } catch (e) {
        debugPrint('[BookOrbit] Activity: readying $d failed: $e');
      }
    }
  }

  void _remember() {
    _memory
      ..day = _day
      ..mode = _mode
      ..shownDay = _shownDay
      ..weekDays = _weekDays
      ..year = _year
      ..period = _period
      ..sort = _sort
      ..filter = _filter;
  }

  void _rated(ForkHistoryRead read) {
    final day = _shownDay;
    _period = _period?.withRead(read);
    if (day != null) {
      _shownDay = (day: day.day, finished: [for (final r in day.finished) r.id == read.id ? read : r]);
    }
    final year = _year;
    if (year != null) {
      _year = (summary: year.summary, reads: [for (final r in year.reads) r.id == read.id ? read : r]);
    }
    _remember();
    if (mounted) setState(() {});
  }

  /// [fromPanel] closes the panel the read was opened from before showing a
  /// day, and hears about its stars so the panel's list keeps them.
  void _openRead(ForkHistoryRead read, {({VoidCallback close, ValueChanged<ForkHistoryRead> rated})? fromPanel}) =>
      unawaited(
        _forkOpenRead(
          context,
          read,
          onRated: (r) {
            _rated(r);
            fromPanel?.rated(r);
          },
          onSessionChanged: _sessionChanged,
          onDay: (day) {
            if (!mounted) return;
            fromPanel?.close();
            if (_scroll.hasClients)
              unawaited(_scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut));
            unawaited(_select(day, ForkActivityMode.day));
          },
        ),
      );

  Future<void> _session(ForkHistorySession session) async {
    if (await _forkOpenSession(context, session) && mounted) await _sessionChanged();
  }

  /// A session was edited or deleted: the Stats numbers and this view reload.
  Future<void> _sessionChanged() async {
    await _api?.forkHistoryForgetStats();
    if (!mounted) return;
    widget.onChanged?.call();
    await _select(_day, _mode, refresh: true);
  }

  /// The pill: Today goes to today; the others show the picked day's stretch.
  void _pick(ForkActivityMode mode) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_select(mode == ForkActivityMode.day ? _today : _day, mode));
  }

  /// A day tapped in a week or month opens it.
  void _openDay(String day) => unawaited(_select(day, ForkActivityMode.day));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final api = _api;
    final busy = _goingDay != null;

    final children = <Widget>[
      if (widget.pushed) forkStatsBackButton(),
      const AbsorbPageHeader(title: 'Your Activity', padding: EdgeInsets.only(top: 12)),
      const SizedBox(height: 24),
      widget.tabs,
    ];
    // Always there, so a load starting doesn't move the page.
    final bar = SizedBox(
      height: 2,
      child: busy ? LinearProgressIndicator(minHeight: 2, color: cs.primary.withValues(alpha: 0.5)) : null,
    );
    if (api == null) {
      // Activity is only offered on BookOrbit.
    } else if (_failed) {
      children.add(
        SizedBox(
          height: 200,
          child: ForkLoadFailed(message: _kLoadFailed, onRetry: () => unawaited(_select(_day, _mode, refresh: true))),
        ),
      );
    } else if (!_has(_mode)) {
      // Everything below the tabs waits for what it shows.
      children.add(const SizedBox(height: 200, child: _Loading()));
    } else {
      children.addAll(switch (_mode) {
        ForkActivityMode.day => _dayView(api, bar),
        ForkActivityMode.week => _weekView(api, bar),
        ForkActivityMode.month => _monthView(api, bar),
        ForkActivityMode.year => _yearView(api, bar),
      });
    }

    return Stack(
      children: [
        ListView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(20, 0, 20, 32 + forkStatsMediaPillClearance + forkCardRoom(context) + forkTabsRoom(context)),
          children: children,
        ),
        if (api != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: forkSwitcherInset + forkTabsRoom(context),
            child: ForkOverCard(
              inset: forkSwitcherInset,
              child: ForkStatsMediaPill(
                // Another day in Day mode lights nothing, so Today still goes to today.
                value: _mode == ForkActivityMode.day && _day != _today ? '' : _mode.name,
                options: [for (final m in ForkActivityMode.values) (value: m.name, label: m.label)],
                onChanged: (name) => _pick(ForkActivityMode.values.byName(name)),
                hideOnScroll: !widget.pushed,
              ),
            ),
          ),
      ],
    );
  }

  Map<String, num> get _daySeconds => forkHistoryDaySeconds(widget.stats);

  String? get _earliest => _daySeconds.entries
      .where((e) => e.value > 0)
      .map((e) => e.key)
      .fold<String?>(null, (low, d) => low == null || d.compareTo(low) < 0 ? d : low);

  Widget _calendar({Set<String>? selectedDays, required ValueChanged<String> onDay}) {
    final busy = _goingDay != null;
    final month = _mode == ForkActivityMode.month;
    return ForkActivityCalendar(
      selected: _day,
      month: month,
      today: _today,
      firstWeekday: _firstWeekday,
      daySeconds: _daySeconds,
      finishedDays: {for (final r in _period!.finished) ?r.endedOn},
      earliest: _earliest,
      selectedDays: selectedDays,
      onDay: busy ? null : onDay,
      onStep: busy
          ? null
          : (by) => unawaited(_select(forkHistoryStep(_day, month: month, by: by, today: _today), _mode)),
    );
  }

  List<Widget> _dayView(BookOrbitApiService api, Widget bar) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final shown = _shownDay!;
    return [
      _calendar(onDay: (day) => unawaited(_select(day, ForkActivityMode.day))),
      bar,
      const SizedBox(height: 16),
      Text.rich(
        TextSpan(
          children: [
            TextSpan(text: _day == _today ? 'Today' : forkHistoryDayTitle(_day)),
            if (_day == _today)
              TextSpan(
                text: '  ${forkHistoryDayTitle(_day)}',
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w400),
              ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 10),
      ForkHistoryDayTimeline(
        day: shown.day,
        embedded: true,
        finished: [
          for (final read in shown.finished)
            _FinishedRow(
              read: read,
              cover: ForkSmallCover(api: api, bookId: _bookIdOf(read), width: 44, height: 44),
              onTap: () => _openRead(read),
            ),
        ],
        coverOf: (id, listening) => _sessionCover(api, id, listening),
        onSession: (s) => unawaited(_session(s)),
      ),
    ];
  }

  /// A week or month's total, with how many days and books it holds.
  Widget _stretchTotal(num seconds, String facts) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 12,
      children: [
        _BigTime(seconds: seconds),
        Text(facts, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ],
    );
  }

  /// The books finished in a week or month: one as its row, more as their
  /// covers, which open them all in a panel.
  List<Widget> _finished(BookOrbitApiService api, String title) {
    final reads = _period!.finished;
    if (reads.isEmpty) return const [];
    if (reads.length == 1) {
      final read = reads.single;
      return [
        const _Heading('Finished'),
        _FinishedRow(
          read: read,
          withDate: true,
          cover: ForkSmallCover(api: api, bookId: _bookIdOf(read), width: 44, height: 44),
          onTap: () => _openRead(read),
        ),
      ];
    }
    final cs = Theme.of(context).colorScheme;
    return [
      _Heading('Finished · ${reads.length}'),
      Semantics(
        button: true,
        label: 'Show the ${reads.length} books finished',
        child: InkWell(
          onTap: () => _showFinished(api, title, reads),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final read in reads) ForkSmallCover(api: api, bookId: _bookIdOf(read), width: 44, height: 44),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 20, color: cs.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  void _showFinished(BookOrbitApiService api, String title, List<ForkHistoryRead> reads) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(10))),
        builder: (sheet) {
          final tt = Theme.of(sheet).textTheme;
          final cs = Theme.of(sheet).colorScheme;
          var shown = reads;
          return StatefulBuilder(
            builder: (sheet, setSheet) => DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.6,
              maxChildSize: 0.9,
              builder: (_, controller) => ListView(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text('${reads.length} books', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final read in shown)
                    _FinishedRow(
                      read: read,
                      withDate: true,
                      cover: ForkSmallCover(api: api, bookId: _bookIdOf(read), width: 44, height: 44),
                      onTap: () => _openRead(
                        read,
                        fromPanel: (
                          close: () {
                            if (sheet.mounted) Navigator.of(sheet).pop();
                          },
                          rated: (r) {
                            if (sheet.mounted) setSheet(() => shown = [for (final x in shown) x.id == r.id ? r : x]);
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  bool get _current {
    final range = _rangeOf(_day, _mode);
    return range.from.compareTo(_today) <= 0 && range.to.compareTo(_today) >= 0;
  }

  List<Widget> _weekView(BookOrbitApiService api, Widget bar) {
    final tt = Theme.of(context).textTheme;
    final days = [
      for (final d in _weekDays!)
        if (d.day.sessions.isNotEmpty) d,
    ];
    final seconds = days.fold<num>(0, (sum, d) => sum + d.day.seconds);
    final reading = days.fold<num>(0, (sum, d) => sum + d.day.readingSeconds);
    final listening = days.fold<num>(0, (sum, d) => sum + d.day.listeningSeconds);
    final books = {
      for (final d in days)
        for (final s in d.day.sessions) s.bookId,
    }.length;
    final range = _rangeOf(_day, _mode);
    return [
      _calendar(
        selectedDays: {
          for (final d in forkHistoryWeekDays(_day, _firstWeekday))
            if (d.compareTo(_today) <= 0) d,
        },
        onDay: _openDay,
      ),
      bar,
      const SizedBox(height: 16),
      Text(
        _current ? 'This week' : 'Week of ${forkHistoryDayLabel(range.from)}',
        style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      _stretchTotal(
        seconds,
        [days.length == 1 ? '1 day' : '${days.length} days', books == 1 ? '1 book' : '$books books'].join(' · '),
      ),
      if (reading > 0 || listening > 0) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            if (reading > 0) _Legend(listening: false, label: 'Reading', time: forkHistoryShortTime(reading)),
            if (listening > 0) _Legend(listening: true, label: 'Listening', time: forkHistoryShortTime(listening)),
          ],
        ),
      ],
      ..._finished(api, _current ? 'Finished this week' : 'Finished in the week of ${forkHistoryDayLabel(range.from)}'),
      const _Heading('The week'),
      if (days.isEmpty) const SizedBox(height: 96, child: _Nothing('No sessions this week.')),
      for (final d in days) ...[
        _ForkDayHeading(day: d.day, today: _today, onTap: () => _openDay(d.day.day)),
        ForkHistoryDayTimeline(
          day: d.day,
          embedded: true,
          rowsOnly: true,
          coverOf: (id, listening) => _sessionCover(api, id, listening),
          onSession: (s) => unawaited(_session(s)),
        ),
      ],
    ];
  }

  List<Widget> _monthView(BookOrbitApiService api, Widget bar) {
    final tt = Theme.of(context).textTheme;
    final period = _period!;
    final range = _rangeOf(_day, _mode);
    final active = [
      for (final e in _daySeconds.entries)
        if (e.key.compareTo(range.from) >= 0 && e.key.compareTo(range.to) <= 0 && e.value > 0) e.value,
    ];
    final title = _current
        ? 'This month'
        : forkHistoryMonthTitle(DateTime(int.parse(_day.substring(0, 4)), int.parse(_day.substring(5, 7))));
    return [
      _calendar(onDay: _openDay),
      bar,
      const SizedBox(height: 16),
      Text(title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      _stretchTotal(
        active.fold<num>(0, (sum, s) => sum + s),
        [
          active.length == 1 ? '1 day' : '${active.length} days',
          period.books.length == 1 ? '1 book' : '${period.books.length} books',
        ].join(' · '),
      ),
      ..._finished(api, _current ? 'Finished this month' : 'Finished in $title'),
      if (period.finished.isEmpty && period.reading.isEmpty)
        const SizedBox(height: 96, child: _Nothing('Nothing finished or read.')),
      if (period.reading.isNotEmpty) ...[
        const _Heading('Reading'),
        for (final book in period.reading)
          _PeriodBookRow(
            book: book,
            cover: ForkSmallCover(api: api, bookId: book.bookId, width: 44, height: 44),
            onTap: () => showBookDetailSheet(context, book.bookId),
          ),
      ],
    ];
  }

  static const double _yearCover = 56;

  /// Covers per row and their size, so a row fills the width with no gap at the end.
  ({int perRow, double size}) _yearGrid() {
    final avail = MediaQuery.sizeOf(context).width - 40;
    final perRow = ((avail + 8) / (_yearCover + 8)).floor().clamp(1, 12);
    return (perRow: perRow, size: ((avail - 8 * (perRow - 1)) / perRow).floorToDouble());
  }

  List<Widget> _yearView(BookOrbitApiService api, Widget bar) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final year = _year!;
    final summary = year.summary;
    final reads = forkHistoryYearReads(year.reads, _sort, _filter);
    final now = DateTime.now();
    final g = _yearGrid();

    Widget cover(ForkHistoryRead read) => Semantics(
      button: true,
      label: read.title ?? 'Untitled',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => _openRead(read),
        borderRadius: BorderRadius.circular(4),
        child: ForkSmallCover(api: api, bookId: _bookIdOf(read), width: g.size, height: g.size),
      ),
    );
    // One list child per row of covers, so a long year builds only what's on screen.
    final perRow = g.perRow;
    Iterable<Widget> grid(List<ForkHistoryRead> items) sync* {
      for (var i = 0; i < items.length; i += perRow) {
        yield Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
          child: Row(
            children: [
              for (final (j, r) in items.skip(i).take(perRow).indexed) ...[
                if (j > 0) const SizedBox(width: 8),
                cover(r),
              ],
            ],
          ),
        );
      }
    }

    final groups = <String, List<ForkHistoryRead>>{};
    if (_sort.byMonth) {
      for (final r in reads) {
        (groups[r.endedOn == null ? '' : r.endedOn!.substring(0, 7)] ??= []).add(r);
      }
    }
    // A filter narrows the figure and the bars to what the grid shows.
    final filtered = _filter != ForkYearFilter.all;
    final perMonth = filtered
        ? [
            for (var m = 1; m <= 12; m++)
              (
                month: m,
                reads: reads.where((r) => r.endedOn != null && int.parse(r.endedOn!.substring(5, 7)) == m).length,
              ),
          ]
        : [for (final m in summary.months) (month: m.month, reads: m.reads)];
    final most = perMonth.fold<int>(0, (m, e) => e.reads > m ? e.reads : m);

    return [
      const SizedBox(height: 12),
      Row(
        children: [
          _YearButton(
            label: '${summary.year}',
            icon: Icons.expand_more_rounded,
            trailing: true,
            onTap: () => _yearSheet(api, 0),
          ),
          const SizedBox(width: 8),
          _YearButton(label: _sort.label, icon: Icons.sort_rounded, onTap: () => _yearSheet(api, 1)),
          const SizedBox(width: 8),
          _YearButton(
            label: _filter.label,
            icon: Icons.filter_list_rounded,
            active: _filter != ForkYearFilter.all,
            onTap: () => _yearSheet(api, 2),
          ),
        ],
      ),
      const SizedBox(height: 4),
      bar,
      const SizedBox(height: 12),
      Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${filtered ? reads.length : summary.reads}',
              style: tt.displaySmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            TextSpan(
              text: filtered ? ' ${_filter.label.toLowerCase()}' : ' finished',
              style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
      Text(
        filtered
            ? 'of ${summary.reads} finished in ${summary.year}'
            : [
                if (summary.books != summary.reads) '${summary.books} books',
                if (summary.seconds > 0) forkHistoryReadTime(summary.seconds),
                if (summary.daysRead > 0) '${summary.daysRead} days',
              ].join(' · '),
        style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
      if (most > 0) ...[
        const SizedBox(height: 16),
        SizedBox(
          // Bars get 48; the two labels grow with the text size.
          height: 48 + MediaQuery.textScalerOf(context).scale(36),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final m in perMonth) ...[
                if (m.month > 1) const SizedBox(width: 4),
                Expanded(
                  child: _MonthBar(
                    month: m.month,
                    reads: m.reads,
                    most: most,
                    current: summary.year == now.year && m.month == now.month,
                    onTap: summary.year > now.year || (summary.year == now.year && m.month > now.month)
                        ? null
                        : () {
                            final last = DateTime(summary.year, m.month + 1, 0);
                            final day = forkDayKey(last);
                            unawaited(_select(day.compareTo(_today) > 0 ? _today : day, ForkActivityMode.month));
                          },
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
      if (reads.isEmpty)
        const SizedBox(height: 96, child: _Nothing('No books match.'))
      else if (_sort.byMonth)
        for (final g in groups.entries) ...[
          _Heading(
            g.key.isEmpty
                ? 'Undated · ${g.value.length}'
                : '${forkHistoryMonthTitle(DateTime(int.parse(g.key.substring(0, 4)), int.parse(g.key.substring(5, 7)))).split(' ').first} · ${g.value.length}',
          ),
          ...grid(g.value),
        ]
      else ...[_Heading('${_sort.label} · ${reads.length}'), ...grid(reads)],
    ];
  }

  /// The year sheet, as the Library's sort sheet: Year, Sort and Filter.
  void _yearSheet(BookOrbitApiService api, int tab) {
    final summary = _year!.summary;
    var shown = tab;
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(10))),
        builder: (sheet) => StatefulBuilder(
          builder: (sheet, setSheet) {
            void apply(VoidCallback change) {
              if (!mounted) return;
              setState(() {
                change();
                _remember();
              });
              setSheet(() {});
            }

            final chips = switch (shown) {
              0 => [
                for (final y in forkHistoryYearChoices(summary, DateTime.now().year))
                  _SheetChip(
                    label: y.reads == null ? '${y.year}' : '${y.year} · ${y.reads}',
                    selected: y.year == summary.year,
                    onTap: () {
                      Navigator.of(sheet).pop();
                      final day = y.year == DateTime.now().year ? _today : '${y.year}-12-31';
                      unawaited(_select(day, ForkActivityMode.year));
                    },
                  ),
              ],
              1 => [
                for (final sort in ForkYearSort.values)
                  _SheetChip(label: sort.label, selected: sort == _sort, onTap: () => apply(() => _sort = sort)),
              ],
              _ => [
                for (final filter in ForkYearFilter.values)
                  _SheetChip(
                    label: filter.label,
                    selected: filter == _filter,
                    onTap: () => apply(() => _filter = filter),
                  ),
              ],
            };
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ForkSegmented<int>(
                    segments: const [ForkSegment(0, 'Year'), ForkSegment(1, 'Sort'), ForkSegment(2, 'Filter')],
                    selected: shown,
                    onChanged: (i) => setSheet(() => shown = i),
                  ),
                  const SizedBox(height: 16),
                  Wrap(spacing: 8, runSpacing: 8, children: chips),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A Year view control: the year, the sort or the filter, opening the sheet.
class _YearButton extends StatelessWidget {
  const _YearButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.trailing = false,
    this.active = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  /// The icon after the label, as a menu's arrow.
  final bool trailing;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final color = active ? cs.primary : cs.onSurface;
    final glyph = Icon(icon, size: 18, color: trailing ? cs.primary : color);
    return Flexible(
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          visualDensity: VisualDensity.compact,
          side: BorderSide(color: active ? cs.primary.withValues(alpha: 0.5) : cs.onSurface.withValues(alpha: 0.15)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!trailing) ...[glyph, const SizedBox(width: 6)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tt.labelLarge?.copyWith(color: color, fontWeight: FontWeight.w600),
              ),
            ),
            if (trailing) ...[const SizedBox(width: 2), glyph],
          ],
        ),
      ),
    );
  }
}

class _SheetChip extends StatelessWidget {
  const _SheetChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? cs.primary.withValues(alpha: 0.15) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: selected ? Colors.transparent : cs.onSurface.withValues(alpha: 0.15)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              label,
              style: tt.labelLarge?.copyWith(
                color: selected ? cs.primary : cs.onSurface,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One month of the Year view's bar chart: books finished, and its initial.
class _MonthBar extends StatelessWidget {
  const _MonthBar({required this.month, required this.reads, required this.most, required this.current, this.onTap});

  final int month;
  final int reads;
  final int most;
  final bool current;
  final VoidCallback? onTap;

  static const _initials = ['J', 'F', 'M', 'A', 'M', 'J', 'J', 'A', 'S', 'O', 'N', 'D'];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final share = most == 0 ? 0.0 : reads / most;
    return Semantics(
      button: onTap != null,
      label: '${forkHistoryMonthTitle(DateTime(2000, month)).split(' ').first}, $reads finished',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Column(
          children: [
            // The count sits on its bar; the bar gets what the labels leave, so
            // larger text shortens the bars instead of overflowing.
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final label = MediaQuery.textScalerOf(context).scale(10) * 1.6 + 2;
                  final room = (box.maxHeight - label).clamp(2.0, double.infinity);
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (reads > 0) ...[
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '$reads',
                            maxLines: 1,
                            softWrap: false,
                            style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontSize: 10),
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Container(
                        height: reads == 0 ? 2 : (room * (0.1 + 0.9 * share)).clamp(2.0, room),
                        decoration: BoxDecoration(
                          color: current ? cs.primary : cs.primary.withValues(alpha: reads == 0 ? 0.12 : 0.4),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _initials[month - 1],
              style: tt.labelSmall?.copyWith(color: current ? cs.primary : cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// A section heading: the label in the accent colour and a rule after it.
class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Row(
        children: [
          Text(
            text,
            style: tt.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 10),
          Expanded(child: Container(height: 1, color: cs.onSurface.withValues(alpha: 0.1))),
        ],
      ),
    );
  }
}

/// A book opened in the week or month, with its time there.
class _PeriodBookRow extends StatelessWidget {
  const _PeriodBookRow({required this.book, required this.cover, required this.onTap});

  final ForkPeriodBook book;
  final Widget cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            cover,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title ?? 'Untitled',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(book.facts, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// A week of days, or a month when expanded, shaded by time spent, with a dot
/// on each day a book was finished. Any day up to today can be selected.
/// A day's name and time over its sessions, as a week or a read lists them.
class _ForkDayHeading extends StatelessWidget {
  const _ForkDayHeading({required this.day, required this.today, this.onTap});

  final ForkHistoryDay day;
  final String today;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final label = day.day == today
        ? 'Today'
        : '${forkHistoryWeekday(day.day)}, ${forkHistoryDayLabel(day.day)}'
              '${day.day.substring(0, 4) == today.substring(0, 4) ? '' : ', ${day.day.substring(0, 4)}'}';
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 6),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: label),
                      TextSpan(
                        text: '  ${forkHistoryShortTime(day.seconds)}',
                        style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w400),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (onTap != null) Icon(Icons.chevron_right_rounded, size: 20, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class ForkActivityCalendar extends StatelessWidget {
  const ForkActivityCalendar({
    super.key,
    required this.selected,
    required this.month,
    required this.today,
    required this.daySeconds,
    required this.finishedDays,
    required this.onDay,
    required this.onStep,
    this.onExpand,
    this.firstWeekday = 0,
    this.earliest,
    this.selectedDays,
  });

  final String selected;

  /// Shows [selected]'s month instead of its week.
  final bool month;
  final String today;
  final int firstWeekday;
  final Map<String, num> daySeconds;
  final Set<String> finishedDays;
  final String? earliest;

  /// Null while a day loads.
  final ValueChanged<String>? onDay;
  final ValueChanged<int>? onStep;

  /// With this, a row under the days says what the dot means and switches
  /// between a week and a month.
  final VoidCallback? onExpand;

  /// Days drawn as selected instead of [selected] alone, such as a whole week.
  /// Each of them can still be tapped.
  final Set<String>? selectedDays;

  static const finishedColor = Color(0xFFE9C15C);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final ml = MaterialLocalizations.of(context);
    final date = forkHistoryDate(selected);
    final week = forkHistoryWeekDays(selected, firstWeekday);
    final cells = month ? forkHistoryMonthCells(DateTime(date.year, date.month), firstWeekday) : week;
    final range = month ? forkHistoryMonthRange(selected) : (from: week.first, to: week.last);
    final low = earliest;
    final canBack = low == null || range.from.compareTo(low) > 0;
    final canForward = range.to.compareTo(today) < 0;
    final steps = forkHistoryHeatSteps(daySeconds);

    Widget cell(String? day) {
      if (day == null) return const SizedBox.shrink();
      final heat = forkHistoryHeat(daySeconds[day], steps);
      final future = day.compareTo(today) > 0;
      final fill = switch (heat) {
        1 => cs.primary.withValues(alpha: 0.16),
        2 => cs.primary.withValues(alpha: 0.36),
        3 => cs.primary.withValues(alpha: 0.62),
        _ => cs.onSurface.withValues(alpha: 0.04),
      };
      final ink = future ? cs.onSurface.withValues(alpha: 0.25) : cs.onSurface;
      final isSelected = selectedDays?.contains(day) ?? day == selected;
      final side = isSelected
          ? BorderSide(color: cs.onSurface, width: 1.5)
          : day == today
          ? BorderSide(color: cs.primary.withValues(alpha: 0.7))
          : BorderSide.none;
      final open = onDay;
      return Semantics(
        container: true,
        button: !future,
        selected: isSelected,
        label: forkHistoryDayTitle(day) + (finishedDays.contains(day) ? ', finished a book' : ''),
        excludeSemantics: true,
        child: Material(
          color: future ? Colors.transparent : fill,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: side),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: future || open == null || (isSelected && selectedDays == null) ? null : () => open(day),
            child: Stack(
              children: [
                Center(
                  child: Text(
                    '${int.parse(day.substring(8))}',
                    maxLines: 1,
                    style: tt.labelMedium?.copyWith(
                      color: ink,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ),
                if (finishedDays.contains(day))
                  const Positioned(
                    top: 3,
                    right: 3,
                    child: SizedBox(
                      width: 5,
                      height: 5,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: finishedColor, shape: BoxShape.circle),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    final weeks = <List<String?>>[
      for (var i = 0; i < cells.length; i += 7) [for (var j = i; j < i + 7; j++) j < cells.length ? cells[j] : null],
    ];
    final muted = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final step = onStep;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.onSurface.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: month ? 'Previous month' : 'Previous week',
                onPressed: canBack && step != null ? () => step(-1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  month ? forkHistoryMonthTitle(DateTime(date.year, date.month)) : forkHistoryWeekTitle(week),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: month ? 'Next month' : 'Next week',
                onPressed: canForward && step != null ? () => step(1) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Text(
                    ml.narrowWeekdays[(firstWeekday + i) % 7],
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: muted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (final row in weeks)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  for (var i = 0; i < 7; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Expanded(
                      child: SizedBox(height: month ? 34 : 30, child: cell(row[i])),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 6),
          if (onExpand != null)
            Row(
              children: [
                const SizedBox(width: 8),
                const SizedBox(
                  width: 6,
                  height: 6,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: finishedColor, shape: BoxShape.circle),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('Finished a book', maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                ),
                TextButton.icon(
                  onPressed: onExpand,
                  style: TextButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                  icon: Icon(month ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20),
                  label: Text(month ? 'Week' : 'Month'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Opens a day's panel (from the Stats tab's heatmap) and returns whether a
/// session changed in it. A day that loads quickly opens whole; a slow one
/// shows its spinner until all of it is there. [stats] are the Stats numbers,
/// for comparing the day with a usual one.
Future<bool> forkOpenHistoryDay(BuildContext context, DateTime date, {Map<String, dynamic>? stats}) async {
  final api = _bookOrbit(context);
  if (api == null || _opening) return false;
  _opening = true;
  final _DayData? ready;
  final Future<_DayData> first;
  final String day;
  try {
    day = forkDayKey(date);
    first = _loadDay(context, api, day, stats: stats);
    ready = await _within(first, const Duration(milliseconds: 250));
    if (!context.mounted) return false;
  } finally {
    _opening = false;
  }
  var changed = false;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.9,
      child: _DayPanel(
        api: api,
        day: day,
        initial: ready,
        pending: first,
        stats: stats,
        onChanged: () => changed = true,
      ),
    ),
  );
  return changed;
}

/// Ignores a second tap while a panel or a read is getting ready to open.
bool _opening = false;

/// A day's timeline with the reads finished on it.
typedef _DayData = ({ForkHistoryDay day, List<ForkHistoryRead> finished});

/// Loads a day and the reads finished on it. Those come from the server, so a
/// day far back in the list, or opened from the Stats tab, lists them all;
/// [known] reads stand in if that fails.
Future<_DayData> _loadDay(
  BuildContext context,
  BookOrbitApiService api,
  String day, {
  List<ForkHistoryRead>? known,
  Map<String, dynamic>? stats,
}) async {
  final finishing = api
      .forkHistoryReadsOn(day)
      .then<List<ForkHistoryRead>?>(
        (r) => r,
        onError: (Object e) {
          debugPrint('[BookOrbit] Activity: reads of $day failed: $e');
          return null;
        },
      );
  final loaded = await api.forkHistoryDay(day, stats: stats);
  final finished = await finishing ?? [...?known?.where((r) => r.endedOn == day)];
  if (context.mounted) {
    final entries = forkHistoryEntries(loaded.sessions, day);
    await _readyCovers(
      context,
      api,
      [
        ...finished.map(_bookIdOf).nonNulls,
        for (final e in entries)
          if (e.listening) e.first.bookId,
      ],
      44,
      ebookIds: [
        for (final e in entries)
          if (!e.listening) e.first.bookId,
      ],
    );
  }
  return (day: loaded, finished: finished);
}

/// What [future] gives within [wait], or null when it takes longer or fails.
Future<T?> _within<T>(Future<T> future, Duration wait) async {
  T? value;
  final settled = future.then<void>((v) => value = v, onError: (Object _) {});
  await Future.any([settled, Future<void>.delayed(wait)]);
  return value;
}

class _DayPanel extends StatefulWidget {
  const _DayPanel({
    required this.api,
    required this.day,
    required this.initial,
    required this.pending,
    required this.onChanged,
    this.stats,
  });

  final BookOrbitApiService api;
  final String day;
  final _DayData? initial;
  final Future<_DayData> pending;
  final Map<String, dynamic>? stats;
  final VoidCallback onChanged;

  @override
  State<_DayPanel> createState() => _DayPanelState();
}

class _DayPanelState extends State<_DayPanel> {
  late String _day = widget.day;
  _DayData? _shown;
  bool _failed = false;

  /// The day being loaded while the last one stays on screen.
  String? _going;

  /// Counts loads, so only the newest one lands.
  int _load = 0;
  final _scroll = ScrollController();

  Future<_DayData> _fetch(String day) => _loadDay(context, widget.api, day, stats: widget.stats);

  @override
  void initState() {
    super.initState();
    _shown = widget.initial;
    if (_shown == null) unawaited(_await(widget.day, widget.pending));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _await(String day, Future<_DayData> load) async {
    final at = ++_load;
    try {
      final loaded = await load;
      if (!mounted || at != _load) return;
      setState(() {
        _day = day;
        _shown = loaded;
        _going = null;
        _failed = false;
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (e) {
      debugPrint('[BookOrbit] Activity: day $day failed: $e');
      if (mounted && at == _load) {
        setState(() {
          _going = null;
          _failed = _shown == null || _shown!.day.day != day;
          if (_failed) _day = day;
        });
      }
    }
  }

  /// Moves a day. The current one stays until the next has loaded, so the
  /// title and timeline always change together.
  void _shift(int by) {
    final next = forkDayKey(forkHistoryDate(_going ?? _day).add(Duration(days: by)));
    setState(() => _going = next);
    unawaited(_await(next, _fetch(next)));
  }

  Future<void> _openSession(ForkHistorySession session) async {
    if (await _forkOpenSession(context, session) && mounted) {
      widget.onChanged();
      await _await(_day, _fetch(_day));
    }
  }

  void _rated(ForkHistoryRead read) {
    final shown = _shown;
    if (mounted && shown != null) {
      setState(() => _shown = (day: shown.day, finished: [for (final r in shown.finished) r.id == read.id ? read : r]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final shown = _shown;
    final today = forkDayKey(DateTime.now());
    final busy = _going != null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 8, 4),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Previous day',
                onPressed: busy ? null : () => _shift(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  _day == today ? 'Today' : forkHistoryDayTitle(_day),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: 'Next day',
                onPressed: busy || _day.compareTo(today) >= 0 ? null : () => _shift(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
              TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
            ],
          ),
        ),
        // Always there, so a day loading doesn't move the timeline.
        SizedBox(
          height: 2,
          child: busy ? LinearProgressIndicator(minHeight: 2, color: cs.primary.withValues(alpha: 0.5)) : null,
        ),
        Expanded(
          child: _failed
              ? ForkLoadFailed(
                  message: _kLoadFailed,
                  onRetry: () {
                    setState(() => _failed = false);
                    unawaited(_await(_day, _fetch(_day)));
                  },
                )
              : shown == null
              ? const _Loading()
              : ForkHistoryDayTimeline(
                  day: shown.day,
                  controller: _scroll,
                  finished: [
                    for (final read in shown.finished)
                      _FinishedRow(
                        read: read,
                        cover: ForkSmallCover(api: widget.api, bookId: _bookIdOf(read), width: 44, height: 44),
                        onTap: () => unawaited(_forkOpenRead(context, read, onRated: _rated)),
                      ),
                  ],
                  coverOf: (id, listening) => _sessionCover(widget.api, id, listening),
                  onSession: _openSession,
                ),
        ),
      ],
    );
  }
}

/// Opens a session's sheet, or its book when the session has no details.
/// Returns whether the session was changed.
Future<bool> _forkOpenSession(BuildContext context, ForkHistorySession session) async {
  final detail = session.detail;
  if (detail == null) {
    showBookDetailSheet(context, session.bookId);
    return false;
  }
  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => SessionDetailsSheet(session: detail),
  );
  return changed == true;
}

/// A finished read in a day's or a stretch's list, with its finish date when
/// [withDate].
class _FinishedRow extends StatelessWidget {
  const _FinishedRow({required this.read, required this.cover, required this.onTap, this.withDate = false});

  final ForkHistoryRead read;
  final Widget cover;
  final VoidCallback onTap;
  final bool withDate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final label = read.readLabel;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            cover,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    read.title ?? 'Untitled',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    [
                      if (withDate && read.endedOn != null) forkHistoryDayLabel(read.endedOn!),
                      forkHistorySpan(read),
                      ?label,
                    ].join(' · '),
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// Opens a finished read's details. Its highlights and journal load first,
/// briefly, so the sheet opens whole.
Future<void> _forkOpenRead(
  BuildContext context,
  ForkHistoryRead read, {
  ValueChanged<ForkHistoryRead>? onRated,
  ValueChanged<String>? onDay,
  VoidCallback? onSessionChanged,
}) async {
  final api = _bookOrbit(context);
  if (api == null || _opening) return;
  _opening = true;
  final Future<ForkHistoryMarks>? marks;
  final ForkHistoryMarks? readyMarks;
  final Future<List<ForkHistoryDay>>? days;
  final List<ForkHistoryDay>? readyDays;
  try {
    marks = read.hasMarks ? api.forkHistoryMarks(read.id) : null;
    days = read.sessions > 0 ? api.forkHistoryReadDays(read) : null;
    final waits = <Future<void>>[
      if (marks != null) _within(marks, const Duration(milliseconds: 700)),
      if (days != null) _within(days, const Duration(milliseconds: 700)),
      if (read.bookId != null) _readyCovers(context, api, [_bookIdOf(read)!], 72),
      if (read.bookId != null) _readyCovers(context, api, [_bookIdOf(read)!], 44, ebookIds: [_bookIdOf(read)!]),
    ];
    await Future.wait(waits).timeout(const Duration(milliseconds: 900), onTimeout: () => const []);
    if (!context.mounted) return;
    readyMarks = marks == null ? null : await _within(marks, Duration.zero);
    readyDays = days == null ? null : await _within(days, Duration.zero);
    if (!context.mounted) return;
  } finally {
    _opening = false;
  }
  final day = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (_) => ForkReadSheet(
      api: api,
      read: read,
      marks: readyMarks,
      pendingMarks: readyMarks == null ? marks : null,
      days: readyDays,
      pendingDays: readyDays == null ? days : null,
      onRated: onRated,
      onSessionChanged: onSessionChanged,
      canOpenDay: onDay != null,
    ),
  );
  if (day != null) onDay?.call(day);
}

/// A finished read's details: when, how long, from where, its stars, and what
/// was highlighted or written during it. Pops with its finish day when "See"
/// that day is tapped.
class ForkReadSheet extends StatefulWidget {
  const ForkReadSheet({
    super.key,
    required this.api,
    required this.read,
    this.marks,
    this.pendingMarks,
    this.days,
    this.pendingDays,
    this.onRated,
    this.onSessionChanged,
    this.canOpenDay = true,
  });

  final BookOrbitApiService? api;
  final ForkHistoryRead read;
  final ForkHistoryMarks? marks;
  final Future<ForkHistoryMarks>? pendingMarks;

  /// The read's sessions by day, newest first, or still loading.
  final List<ForkHistoryDay>? days;
  final Future<List<ForkHistoryDay>>? pendingDays;
  final ValueChanged<ForkHistoryRead>? onRated;

  /// A session opened from the read's timeline was edited or deleted.
  final VoidCallback? onSessionChanged;
  final bool canOpenDay;

  @override
  State<ForkReadSheet> createState() => _ForkReadSheetState();
}

class _ForkReadSheetState extends State<ForkReadSheet> {
  late ForkHistoryRead _read = widget.read;
  late ForkHistoryMarks? _marks = widget.marks;
  bool _marksFailed = false;
  late List<ForkHistoryDay>? _days = widget.days;
  bool _daysFailed = false;

  /// Days shown before "Show all".
  static const _firstDays = 7;
  bool _allDays = false;
  bool _saving = false;

  /// The stars last tapped, sent once the save going now is done.
  int? _want;
  bool _wantSent = true;

  /// What the server last said.
  late ({int? rating, num? exact}) _saved = (
    rating: widget.read.rating,
    exact: widget.read.ratingExact,
  );

  @override
  void initState() {
    super.initState();
    final pending = widget.pendingMarks;
    if (_marks == null && pending != null) {
      pending.then(
        (m) {
          if (mounted) setState(() => _marks = m);
        },
        onError: (Object e) {
          debugPrint('[BookOrbit] Activity: marks failed: $e');
          if (mounted) setState(() => _marksFailed = true);
        },
      );
    }
    final days = widget.pendingDays;
    if (_days == null && days != null) {
      days.then(
        (d) {
          if (mounted) setState(() => _days = d);
        },
        onError: (Object e) {
          debugPrint('[BookOrbit] Activity: read sessions failed: $e');
          if (mounted) setState(() => _daysFailed = true);
        },
      );
    }
  }

  /// Opens a session; when it was changed, the read's sessions load again and
  /// the screen under the sheet hears of it.
  Future<void> _openSession(ForkHistorySession session) async {
    if (!await _forkOpenSession(context, session) || !mounted) return;
    widget.onSessionChanged?.call();
    final api = widget.api;
    if (api == null) return;
    // The old timeline stays until the new one is in, so nothing collapses.
    try {
      final days = await api.forkHistoryReadDays(_read);
      if (mounted) {
        setState(() {
          _days = days;
          _daysFailed = false;
          _read = _read.withTime(days);
        });
      }
    } catch (e) {
      debugPrint('[BookOrbit] Activity: read sessions failed: $e');
      if (mounted) setState(() => _daysFailed = true);
    }
  }

  /// Shows the tapped stars at once (tapping the shown value clears it) and
  /// saves them. Taps during a save are kept and the last one is sent next.
  void _rate(int stars) {
    if (widget.api == null) return;
    final next = _read.withTappedRating(stars);
    setState(() => _read = next);
    _want = next.rating;
    _wantSent = false;
    if (!_saving) unawaited(_save());
  }

  Future<void> _save() async {
    final api = widget.api!;
    // The root navigator outlives this sheet, so a late failure still shows.
    final navigator = Navigator.maybeOf(context, rootNavigator: true);
    _saving = true;
    while (!_wantSent) {
      _wantSent = true;
      final target = _want;
      try {
        final rating = await api.forkHistorySetRating(widget.read.id, target);
        _saved = (rating: rating, exact: null);
        // The list hears about it even when this sheet was closed meanwhile.
        widget.onRated?.call(widget.read.withRating(rating));
      } catch (e) {
        debugPrint('[BookOrbit] Activity: rating failed: $e');
        if (_wantSent) showNavigatorOverlayToast(navigator, "Couldn't save the rating.");
      }
    }
    _saving = false;
    if (mounted) {
      setState(() => _read = _read.withRating(_saved.rating, exact: _saved.exact));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final muted = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final read = _read;
    final stars = read.shownRating ?? 0;
    final api = widget.api;
    final bookId = _bookIdOf(read);
    final end = read.endedOn;
    final start = read.startedOn;
    final subtitle = read.subtitle;
    final label = read.readLabel;
    final format = read.format;
    String date(String day) => forkHistoryDayTitle(day).replaceFirst(RegExp(r'^\w+, '), '');

    Widget fact(String name, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(name, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ),
          Expanded(child: value),
        ],
      ),
    );
    Text plain(String text) => Text(text, style: tt.bodyMedium);

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (api != null) ForkSmallCover(api: api, bookId: bookId, width: 72, height: 108),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(read.title ?? 'Untitled', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  if (subtitle.isNotEmpty) Text(subtitle, style: muted),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (format != null) _FormatChip(format: format),
                      if (label != null) _RereadChip(label: label),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        fact('Started', plain(start == null ? 'Not recorded' : date(start))),
        fact('Finished', plain(end == null ? 'Not recorded' : date(end))),
        fact('How long', plain(forkHistoryHowLong(read))),
        fact('Time', plain(forkHistoryTimeFact(read))),
        fact('Apps', plain(forkHistorySources(read.sources) ?? 'None recorded')),
        fact(
          'Your rating',
          Wrap(
            children: [
              for (var i = 1; i <= 5; i++)
                Semantics(
                  button: true,
                  selected: stars >= i,
                  label: i == 1 ? '1 star' : '$i stars',
                  excludeSemantics: true,
                  child: InkResponse(
                    onTap: () => _rate(i),
                    radius: 20,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(
                        stars >= i
                            ? Icons.star_rounded
                            : stars == i - 0.5
                            ? Icons.star_half_rounded
                            : Icons.star_outline_rounded,
                        size: 26,
                        color: stars >= i - 0.5
                            ? ForkActivityCalendar.finishedColor
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text('Highlights and journal from this read', style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        if (!read.hasMarks)
          Text('No highlights or journal entries from this read.', style: muted)
        else ...[
          if (_marks case final marks?) ...[
            for (final m in marks.items) _MarkTile(mark: m),
            if (marks.more > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('${marks.more} more', style: muted),
              ),
          ] else if (_marksFailed)
            Text("Couldn't load them.", style: muted)
          else
            const SizedBox(height: 48, child: Center(child: _Spinner())),
        ],
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (bookId != null)
              OutlinedButton(
                style: _buttonStyle,
                onPressed: () => showBookDetailSheet(context, bookId),
                child: const Text('Open book'),
              ),
            if (bookId != null)
              OutlinedButton(
                style: _buttonStyle,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ReadingLogScreen(itemId: bookId, title: read.title ?? ''),
                  ),
                ),
                child: const Text('Reading log'),
              ),
            if (end != null && widget.canOpenDay)
              OutlinedButton(
                style: _buttonStyle,
                onPressed: () => Navigator.of(context).pop(end),
                child: Text('See ${forkHistoryDayLabel(end)}'),
              ),
          ],
        ),
        if (read.sessions > 0) ...[
          const SizedBox(height: 18),
          const _Heading('Sessions'),
          if (_days case final days?) ...[
            for (final d in _allDays ? days : days.take(_firstDays)) ...[
              _ForkDayHeading(
                day: d,
                today: forkDayKey(DateTime.now()),
                onTap: widget.canOpenDay ? () => Navigator.of(context).pop(d.day) : null,
              ),
              ForkHistoryDayTimeline(
                day: d,
                embedded: true,
                rowsOnly: true,
                coverOf: (id, listening) =>
                    api == null ? const SizedBox(width: 44, height: 44) : _sessionCover(api, id, listening),
                onSession: (s) => unawaited(_openSession(s)),
              ),
            ],
            if (days.isEmpty) Text('No sessions found for this read.', style: muted),
            if (!_allDays && days.length > _firstDays)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _allDays = true),
                  child: Text('Show all ${days.length} days'),
                ),
              ),
          ] else if (_daysFailed)
            Text("Couldn't load the sessions.", style: muted)
          else
            const SizedBox(height: 96, child: Center(child: _Spinner())),
        ],
      ],
    );
  }
}

final _buttonStyle = OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)));

class _MarkTile extends StatelessWidget {
  const _MarkTile({required this.mark});

  final ForkHistoryMark mark;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final note = mark.note;
    final chapter = mark.chapter;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border(
          left: BorderSide(color: mark.highlight ? ForkActivityCalendar.finishedColor : cs.primary, width: 3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(mark.text, maxLines: 6, overflow: TextOverflow.ellipsis, style: tt.bodyMedium),
          if (note != null && note.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(note, style: tt.bodySmall),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              [mark.highlight ? 'Highlight' : 'Journal', ?chapter].join(' · '),
              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _FormatChip extends StatelessWidget {
  const _FormatChip({required this.format});

  final String format;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final audio = forkIsListeningFormat(format);
    return forkFormatChip(context, format: format, label: format.toUpperCase(), original: Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: audio ? const Color(0xFF8A5600) : cs.onSurface.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        format.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: audio ? Colors.white : cs.onSurface,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    ));
  }
}

class _RereadChip extends StatelessWidget {
  const _RereadChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.12),
        border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.repeat_rounded, size: 12, color: cs.primary),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// A day's totals over its sessions on a rail, oldest first. Each book has one
/// row per hour with its time added up; a row of several sessions opens to
/// list them. A mark's height follows the time; listening is hatched and
/// reading solid.
class ForkHistoryDayTimeline extends StatefulWidget {
  const ForkHistoryDayTimeline({
    super.key,
    required this.day,
    required this.coverOf,
    required this.onSession,
    this.finished = const [],
    this.controller,
    this.embedded = false,
    this.rowsOnly = false,
  });

  final ForkHistoryDay day;

  /// Only the sessions on their rail, for a week that heads each day itself.
  final bool rowsOnly;

  /// Laid out inside another list instead of scrolling on its own.
  final bool embedded;

  /// The books finished that day, listed above the timeline.
  final List<Widget> finished;
  final ScrollController? controller;
  final Widget Function(String bookId, bool listening) coverOf;
  final ValueChanged<ForkHistorySession> onSession;

  @override
  State<ForkHistoryDayTimeline> createState() => _ForkHistoryDayTimelineState();
}

class _ForkHistoryDayTimelineState extends State<ForkHistoryDayTimeline> {
  /// Open rows, by their first session.
  final _open = <int>{};

  @override
  void didUpdateWidget(ForkHistoryDayTimeline old) {
    super.didUpdateWidget(old);
    if (old.day.day != widget.day.day) _open.clear();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final muted = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final day = widget.day;
    final sessions = day.sessions;
    final embedded = widget.embedded;
    final finishedBlock = [if (widget.finished.isNotEmpty) const _Heading('Finished'), ...widget.finished];
    final physics = embedded ? const NeverScrollableScrollPhysics() : null;
    final padding = embedded ? EdgeInsets.zero : const EdgeInsets.fromLTRB(16, 4, 16, 24);
    if (sessions.isEmpty) {
      return ListView(
        controller: widget.controller,
        shrinkWrap: embedded,
        physics: physics,
        padding: padding,
        children: [
          ...finishedBlock,
          const SizedBox(height: 140, child: _Nothing('No sessions on this day.')),
        ],
      );
    }
    final compared = forkHistoryCompared(day.seconds, day.usualSeconds);
    final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    // Newest first, as is each opened row's own list.
    final entries = forkHistoryEntries(sessions, day.day).reversed.toList();

    String clockOf(ForkHistorySession s) {
      final clock = forkHistoryClock(s.startedAt, use24Hour: use24Hour);
      final carried = s.startedAt.isBefore(forkHistoryDate(day.day));
      return carried ? 'From ${forkHistoryWeekday(forkDayKey(s.startedAt))} $clock' : clock;
    }

    // Each row as it goes down the rail, so the rail knows its ends.
    final rows = <Widget Function(bool first, bool last)>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final at = forkHistoryShownAt(entry.first, day.day);
      final newHour = i == 0 || forkHistoryShownAt(entries[i - 1].first, day.day).hour != at.hour;
      final several = entry.sessions.length > 1;
      final open = _open.contains(entry.first.id);
      rows.add(
        (first, last) => _SessionRow(
          session: entry.summary,
          hour: newHour ? forkHistoryHour(at, use24Hour: use24Hour) : null,
          clock: clockOf(entry.first),
          count: entry.sessions.length,
          open: several ? open : null,
          first: first,
          last: last,
          cover: widget.coverOf(entry.first.bookId, entry.listening),
          onTap: several
              ? () => setState(() => open ? _open.remove(entry.first.id) : _open.add(entry.first.id))
              : () => widget.onSession(entry.first),
        ),
      );
      if (several && open) {
        for (final s in entry.sessions.reversed) {
          rows.add(
            (first, last) => _SubSessionRow(
              session: s,
              clock: clockOf(s),
              first: first,
              last: last,
              onTap: () => widget.onSession(s),
            ),
          );
        }
      }
    }

    return ListView(
      controller: widget.controller,
      shrinkWrap: embedded,
      physics: physics,
      padding: padding,
      children: [
        if (!widget.rowsOnly)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: 12,
                children: [
                  _BigTime(seconds: day.seconds),
                  Text(
                    '${sessions.length == 1 ? '1 session' : '${sessions.length} sessions'} · '
                    '${day.books == 1 ? '1 book' : '${day.books} books'}',
                    style: muted,
                  ),
                ],
              ),
              if (compared != null) ...[const SizedBox(height: 4), Text(compared, style: tt.bodyMedium)],
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  if (day.readingSeconds > 0)
                    _Legend(listening: false, label: 'Reading', time: forkHistoryShortTime(day.readingSeconds)),
                  if (day.listeningSeconds > 0)
                    _Legend(listening: true, label: 'Listening', time: forkHistoryShortTime(day.listeningSeconds)),
                ],
              ),
              ...finishedBlock,
              const _Heading('The day'),
            ],
          ),
        for (var i = 0; i < rows.length; i++) rows[i](i == 0, i == rows.length - 1),
      ],
    );
  }
}

/// One session of an opened row: its time, app and progress, under the
/// row's cover.
class _SubSessionRow extends StatelessWidget {
  const _SubSessionRow({
    required this.session,
    required this.clock,
    required this.first,
    required this.last,
    required this.onTap,
  });

  final ForkHistorySession session;
  final String clock;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final progress = session.progressLabel;
    return InkWell(
      onTap: onTap,
      child: IntrinsicHeight(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(width: 42),
              SizedBox(
                width: 30,
                child: CustomPaint(
                  painter: _RailPainter(
                    line: cs.onSurface.withValues(alpha: 0.16),
                    mark: cs.primary.withValues(alpha: 0.6),
                    markHeight: forkHistoryMarkHeight(session.seconds).clamp(6, 24).toDouble(),
                    listening: session.listening,
                    first: first,
                    last: last,
                    tie: false,
                  ),
                ),
              ),
              const SizedBox(width: 54),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '$clock · ${forkHistorySourceLabel(session.source)}'),
                        if (progress != null)
                          TextSpan(
                            text: '  $progress',
                            style: TextStyle(
                              color: (session.progressDelta ?? 0) > 0 ? cs.primary : cs.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Center(
                child: Text(
                  forkHistoryShortTime(session.seconds),
                  style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 22),
            ],
          ),
        ),
      ),
    );
  }
}

/// "1h 10m" with large numbers and small units.
class _BigTime extends StatelessWidget {
  const _BigTime({required this.seconds});

  final num seconds;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final parts = RegExp(r'(\d+)([a-z]+)').allMatches(forkHistoryShortTime(seconds));
    return Text.rich(
      TextSpan(
        children: [
          for (final part in parts) ...[
            TextSpan(
              text: part[1],
              style: tt.displaySmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            TextSpan(
              text: '${part[2]} ',
              style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.listening, required this.label, required this.time});

  final bool listening;
  final String label;
  final String time;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 14,
          height: 10,
          child: CustomPaint(
            painter: _MarkPainter(color: cs.primary, listening: listening),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$label ',
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                TextSpan(
                  text: time,
                  style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({
    required this.session,
    required this.hour,
    required this.clock,
    required this.first,
    required this.last,
    required this.cover,
    required this.onTap,
    this.count = 1,
    this.open,
  });

  final ForkHistorySession session;

  /// How many sessions the row adds up.
  final int count;

  /// Whether a row of several sessions is opened; null for a single one.
  final bool? open;

  /// The hour's label, on the first session in that hour.
  final String? hour;
  final String clock;
  final bool first;
  final bool last;
  final Widget cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final muted = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final progress = session.progressLabel;
    final kindIcon = session.listening ? Icons.headphones_rounded : Icons.menu_book_rounded;
    return InkWell(
      onTap: onTap,
      child: IntrinsicHeight(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 42,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    hour ?? '',
                    maxLines: 1,
                    textAlign: TextAlign.end,
                    style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ),
              SizedBox(
                width: 30,
                child: CustomPaint(
                  painter: _RailPainter(
                    line: cs.onSurface.withValues(alpha: 0.16),
                    mark: cs.primary,
                    markHeight: forkHistoryMarkHeight(session.seconds),
                    listening: session.listening,
                    first: first,
                    last: last,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Center(child: cover),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session.title ?? 'Untitled',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(kindIcon, size: 12, color: cs.primary),
                          const SizedBox(width: 4),
                          // One line that cuts short, so a narrow row never spills.
                          Flexible(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: count > 1
                                        ? '$clock · $count sessions'
                                        : '$clock · ${forkHistorySourceLabel(session.source)}',
                                  ),
                                  if (progress != null)
                                    TextSpan(
                                      text: '  $progress',
                                      style: TextStyle(
                                        color: (session.progressDelta ?? 0) > 0 ? cs.primary : cs.onSurfaceVariant,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: muted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Center(
                child: Text(
                  forkHistoryShortTime(session.seconds),
                  style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              // Room kept on every row, so the times line up.
              SizedBox(
                width: 22,
                child: open == null
                    ? null
                    : Icon(
                        open! ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The rail through a row: the line, the session's mark on it, and a short tie
/// across to the cover.
class _RailPainter extends CustomPainter {
  const _RailPainter({
    required this.line,
    required this.mark,
    required this.markHeight,
    required this.listening,
    required this.first,
    required this.last,
    this.tie = true,
  });

  final Color line;
  final Color mark;
  final double markHeight;
  final bool listening;
  final bool first;
  final bool last;

  /// Draws the short tie across to a cover.
  final bool tie;

  static const _markWidth = 8.0;
  static const _x = 13.0;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.height / 2;
    final stroke = Paint()
      ..color = line
      ..strokeWidth = 1;
    canvas.drawLine(Offset(_x, first ? middle : 0), Offset(_x, last ? middle : size.height), stroke);
    if (tie) canvas.drawLine(Offset(_x + _markWidth / 2, middle), Offset(size.width - 4, middle), stroke);
    final height = markHeight.clamp(0, size.height - 4).toDouble();
    canvas.save();
    canvas.translate(_x - _markWidth / 2, middle - height / 2);
    _paintMark(canvas, Size(_markWidth, height), mark, listening);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.line != line ||
      old.mark != mark ||
      old.markHeight != markHeight ||
      old.listening != listening ||
      old.first != first ||
      old.last != last ||
      old.tie != tie;
}

/// A session's mark on its own, for the legend.
class _MarkPainter extends CustomPainter {
  const _MarkPainter({required this.color, required this.listening});

  final Color color;
  final bool listening;

  @override
  void paint(Canvas canvas, Size size) => _paintMark(canvas, size, color, listening);

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color || old.listening != listening;
}

void _paintMark(Canvas canvas, Size size, Color color, bool listening) {
  final shape = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(2));
  if (!listening) {
    canvas.drawRRect(shape, Paint()..color = color);
    return;
  }
  canvas.save();
  canvas.clipRRect(shape);
  canvas.drawRect(Offset.zero & size, Paint()..color = color.withValues(alpha: 0.25));
  final hatch = Paint()
    ..color = color
    ..strokeWidth = 1.5;
  for (var x = -size.height; x < size.width; x += 4) {
    canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), hatch);
  }
  canvas.restore();
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    height: 20,
    child: AdaptiveSpinner(
      strokeWidth: 2,
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.24),
    ),
  );
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Center(child: _Spinner());
}

class _Nothing extends StatelessWidget {
  const _Nothing(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}
