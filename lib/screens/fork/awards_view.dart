import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../widgets/fork/mini_player.dart' show forkCardRoom, forkTabsRoom;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/auth_provider.dart';
import '../../services/achievements.dart';
import '../../services/api_service.dart';
import '../../widgets/absorb_page_header.dart';
import '../../widgets/book_detail_sheet.dart' show showBookDetailSheet;
import '../../widgets/fork/load_failed.dart';
import '../../widgets/fork/segmented.dart';
import '../../widgets/overlay_toast.dart';
import '../achievements_screen.dart'
    show
        achievementCategoryLabel,
        achievementHintText,
        achievementIcon,
        achievementProgressText,
        achievementRarityColor,
        achievementRarityLabel;
import '../app_shell.dart';
import 'history_screen.dart' show ForkStatsPane, forkStatsPane, forkStatsBackButton;
import '../../widgets/expressive.dart';

/// Opens the Stats tab on Awards, from anywhere in the app.
Future<void> forkOpenAwards(BuildContext context) async {
  forkStatsPane.value = ForkStatsPane.awards;
  Navigator.of(context).popUntil((route) => route.isFirst);
  AppShell.openStatsGlobal();
}

// ─── What the view shows, worked out from the catalogue ────────────────

/// One earned tier and the medal it belongs to.
typedef ForkAwardUnlock = ({Achievement tier, AchievementEntry entry});

/// Earned tiers, newest first.
List<ForkAwardUnlock> forkAwardsRecent(List<AchievementEntry> entries) {
  final out = <ForkAwardUnlock>[
    for (final e in entries)
      for (final t in e.tiers)
        if (t.earned && t.awardedAt != null) (tier: t, entry: e),
  ];
  out.sort((a, b) {
    final byDate = b.tier.awardedAt!.compareTo(a.tier.awardedAt!);
    // Tiers awarded together: the higher one first.
    return byDate != 0 ? byDate : (b.tier.tier ?? 0).compareTo(a.tier.tier ?? 0);
  });
  return out;
}

/// Earned and total tiers for each rarity.
Map<AchievementRarity, ({int earned, int total})> forkAwardsByRarity(List<Achievement> tiers) => {
  for (final r in AchievementRarity.values)
    r: (earned: tiers.where((t) => t.rarity == r && t.earned).length, total: tiers.where((t) => t.rarity == r).length),
};

/// Medals still counting up, closest to their next tier first.
List<AchievementEntry> forkAwardsClosest(List<AchievementEntry> entries) {
  final out = [
    for (final e in entries)
      if (!e.complete && !(e.nextUnearned?.lockedSecret ?? true) && (e.nextUnearned?.progress ?? 0) > 0) e,
  ];
  out.sort((a, b) => b.nextUnearned!.progress!.compareTo(a.nextUnearned!.progress!));
  return out;
}

/// "3,114 books to go".
String forkAwardsToGo(Achievement next, String? unit, String locale) {
  final left = math.max(0, ((next.threshold ?? 0) - (next.currentProgress ?? 0)).ceil());
  final n = NumberFormat.decimalPattern(locale).format(left);
  if (unit == null) return '$n to go';
  final one = unit.endsWith('s') && left == 1 ? unit.substring(0, unit.length - 1) : unit;
  return '$n $one to go';
}

IconData _categoryIcon(String category) => switch (category) {
  'reading' => Icons.menu_book_rounded,
  'library' => Icons.local_library_rounded,
  'exploration' => Icons.explore_rounded,
  'dedication' => Icons.local_fire_department_rounded,
  'devices' => Icons.smartphone_rounded,
  _ => Icons.emoji_events_rounded,
};

// ─── The view ──────────────────────────────────────────────────────────

/// Kept while the app runs, so Awards opens as it was left.
class _AwardsMemory {
  /// The server and user it belongs to. The API object is made anew on
  /// every read, so it can't say whose this is.
  String? owner;
  AchievementCatalogue? catalogue;
  Map<String, AchievementHint> hints = const {};
  DateTime? loadedAt;
  Future<void>? loading;
  AchievementBucket? filter;
  final Set<String> closed = {};
}

final _memory = _AwardsMemory();

ApiService? _apiOf(BuildContext context) => context.read<AuthProvider>().apiService;

String _ownerOf(BuildContext context) {
  final auth = context.read<AuthProvider>();
  return '${auth.activeServerUrl}|${auth.userId ?? auth.username}';
}

/// Drops the kept catalogue, so Awards loads again next time; Settings calls
/// it when achievements are switched off or on.
void forkAwardsForget() {
  _memory
    ..catalogue = null
    ..hints = const {}
    ..loadedAt = null;
}

Future<void> _load(ApiService api, String owner, {bool fresh = false}) {
  if (_memory.owner != owner) {
    _memory
      ..owner = owner
      ..catalogue = null
      ..hints = const {}
      ..loadedAt = null
      ..loading = null
      ..filter = null
      ..closed.clear();
  }
  if (_memory.loading != null && !fresh) return _memory.loading!;
  final run = () async {
    final results = await Future.wait([api.achievements(fresh: fresh), api.achievementHints()]);
    if (_memory.owner != owner) return;
    final catalogue = results[0] as AchievementCatalogue?;
    if (catalogue != null) {
      _memory
        ..catalogue = catalogue
        ..hints = {for (final h in results[1] as List<AchievementHint>) h.key: h}
        ..loadedAt = DateTime.now();
    }
  }();
  _memory.loading = run.whenComplete(() {
    if (_memory.owner == owner) _memory.loading = null;
  });
  return _memory.loading!;
}

/// BookOrbit achievements, the Stats tab's third pane: the latest unlock,
/// the collection by rarity, what's closest, then every category's medals.
class ForkAwardsView extends StatefulWidget {
  const ForkAwardsView({super.key, required this.tabs, this.pushed = false});

  final Widget tabs;

  /// Stats was pushed as its own page, so it shows a back button.
  final bool pushed;

  /// Loads Awards in the background, so it opens whole.
  static void prefetch(BuildContext context) {
    final api = _apiOf(context);
    if (api == null) return;
    final owner = _ownerOf(context);
    if (_memory.owner == owner && (_memory.catalogue != null || _memory.loading != null)) return;
    unawaited(_load(api, owner));
  }

  /// Pull to refresh while Awards shows.
  static Future<void> refresh() => _current?._reload(fresh: true) ?? Future<void>.value();

  static _ForkAwardsViewState? _current;

  @override
  State<ForkAwardsView> createState() => _ForkAwardsViewState();
}

class _ForkAwardsViewState extends State<ForkAwardsView> {
  ApiService? _api;
  late final String _owner;

  /// Its own, so Awards opens at the top rather than where Stats was.
  final _scroll = ScrollController();

  /// Null until known: whether BookOrbit has achievements turned off.
  bool? _off;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    ForkAwardsView._current = this;
    _api = _apiOf(context);
    _owner = _ownerOf(context);
    final api = _api;
    if (api == null) return;
    final have = _memory.owner == _owner && _memory.catalogue != null;
    final stale = !have || DateTime.now().difference(_memory.loadedAt!) > const Duration(minutes: 5);
    if (stale) unawaited(_reload());
  }

  @override
  void dispose() {
    if (identical(ForkAwardsView._current, this)) ForkAwardsView._current = null;
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload({bool fresh = false}) async {
    final api = _api;
    if (api == null) return;
    if (_failed) setState(() => _failed = false);
    final before = _memory.loadedAt;
    await _load(api, _owner, fresh: fresh);
    if (!mounted) return;
    if (_memory.owner == _owner && _memory.loadedAt != before) {
      setState(() => _off = false);
      return;
    }
    // Nothing new came back: achievements were turned off, or the load
    // failed. Off drops what was kept; a failure keeps it and says so.
    final enabled = await api.achievementsEnabled();
    if (!mounted) return;
    final kept = _memory.owner == _owner && _memory.catalogue != null;
    if (enabled == false) {
      if (_memory.owner == _owner) forkAwardsForget();
      setState(() => _off = true);
      return;
    }
    if (kept) {
      if (fresh)
        showOverlayToast(context, AppLocalizations.of(context)!.achievementsLoadFailed, icon: Icons.cloud_off_rounded);
      return;
    }
    setState(() => _failed = true);
  }

  void _open(AchievementEntry entry) => unawaited(ForkAwardSheet.show(context, entry, _hintFor(entry)));

  AchievementHint? _hintFor(AchievementEntry e) {
    final key = e.nextUnearned?.key;
    return key == null ? null : _memory.hints[key];
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final catalogue = _memory.owner == _owner ? _memory.catalogue : null;

    final children = <Widget>[
      if (widget.pushed) forkStatsBackButton(),
      AbsorbPageHeader(title: l.achievementsTitle, padding: const EdgeInsets.only(top: 12)),
      const SizedBox(height: 24),
      widget.tabs,
    ];

    if (catalogue == null) {
      children.add(
        SizedBox(
          height: 200,
          child: Center(
            child: _off == true
                ? _Message(icon: Icons.emoji_events_outlined, text: l.achievementsTurnedOff)
                : _failed
                ? ForkLoadFailed(
                    icon: Icons.cloud_off_rounded,
                    message: l.achievementsLoadFailed,
                    onRetry: () => unawaited(_reload(fresh: true)),
                  )
                : AdaptiveSpinner(strokeWidth: 2, color: cs.onSurface.withValues(alpha: 0.24)),
          ),
        ),
      );
    } else {
      final entries = catalogue.entries;
      final recent = forkAwardsRecent(entries);
      final closest = forkAwardsClosest(entries);
      final counts = {for (final b in AchievementBucket.values) b: entries.where((e) => e.bucket == b).length};
      final filter = _memory.filter;
      final shown = entries.where((e) => filter == null || e.bucket == filter).toList();
      final categories = [
        ...achievementCategories,
        ...{for (final e in entries) e.category}.where((c) => !achievementCategories.contains(c)),
      ];

      if (recent.isNotEmpty) {
        children.add(_LatestUnlock(recent: recent, onOpen: _open));
        children.add(const SizedBox(height: 12));
      }
      children.add(_Collection(catalogue: catalogue));
      if (closest.isNotEmpty) {
        children.add(const SizedBox(height: 12));
        children.add(
          _Closest(
            entries: closest.take(2).toList(),
            inProgress: counts[AchievementBucket.inProgress]!,
            onOpen: _open,
            onAll: () => setState(() => _memory.filter = AchievementBucket.inProgress),
          ),
        );
      }
      children.add(const SizedBox(height: 20));
      children.add(
        _FilterBar(
          all: entries.length,
          counts: counts,
          selected: filter,
          onChanged: (b) => setState(() => _memory.filter = b),
        ),
      );
      children.add(const SizedBox(height: 12));
      if (shown.isEmpty) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Text(
                l.achievementsNoneMatch,
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
              ),
            ),
          ),
        );
      }
      for (final category in categories) {
        final inShown = shown.where((e) => e.category == category).toList();
        if (inShown.isEmpty) continue;
        final inCategory = entries.where((e) => e.category == category);
        children.add(
          _CategoryCard(
            category: category,
            earned: inCategory.fold<int>(0, (n, e) => n + e.earnedCount),
            total: inCategory.fold<int>(0, (n, e) => n + e.tiers.length),
            entries: inShown,
            open: !_memory.closed.contains(category),
            onToggle: () => setState(() {
              if (!_memory.closed.remove(category)) _memory.closed.add(category);
            }),
            onOpen: _open,
          ),
        );
        children.add(const SizedBox(height: 12));
      }
    }

    return ListView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(20, 0, 20, 32 + forkCardRoom(context) + forkTabsRoom(context)),
      children: children,
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 40, color: cs.onSurfaceVariant.withValues(alpha: 0.4)),
        const SizedBox(height: 12),
        Text(
          text,
          textAlign: TextAlign.center,
          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant.withValues(alpha: 0.7)),
        ),
      ],
    );
  }
}

// ─── Pieces ────────────────────────────────────────────────────────────

BoxDecoration _cardDecoration(ColorScheme cs) => BoxDecoration(
  color: cs.surfaceContainerLow,
  borderRadius: BorderRadius.circular(10),
  border: Border.all(color: cs.onSurface.withValues(alpha: 0.08)),
);

/// [_heading], for tests.
@visibleForTesting
Widget forkAwardsHeading(BuildContext context, String text, {Widget? trailing}) =>
    _heading(context, text, trailing: trailing);

/// Activity's section heading: the label in the accent colour and a rule
/// after it, with [trailing] at the end.
Widget _heading(BuildContext context, String text, {Widget? trailing}) {
  final cs = Theme.of(context).colorScheme;
  final tt = Theme.of(context).textTheme;
  final style = tt.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w600);
  // The rule gives way first. When the two ends still don't fit (large
  // text), the label keeps up to 60% and the end item takes what's left,
  // each cut short rather than overflowing.
  return LayoutBuilder(
    builder: (context, box) {
      const gap = 10.0, minRule = 16.0;
      final label = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final labelWidth = math.min(
        label.width.ceilToDouble(),
        trailing == null ? box.maxWidth - gap - minRule : box.maxWidth * 0.6,
      );
      label.dispose();
      return Row(
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
          const SizedBox(width: gap),
          Expanded(child: Container(height: 1, color: cs.onSurface.withValues(alpha: 0.1))),
          if (trailing != null) ...[
            const SizedBox(width: gap),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.max(0, box.maxWidth - labelWidth - 2 * gap - minRule)),
              child: trailing,
            ),
          ],
        ],
      );
    },
  );
}

/// A rarity, as a small outlined tag.
class ForkRarityTag extends StatelessWidget {
  const ForkRarityTag(this.rarity, {super.key});

  final AchievementRarity rarity;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    final color = achievementRarityColor(rarity);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.7)),
        color: color.withValues(alpha: 0.10),
      ),
      child: Text(
        achievementRarityLabel(l, rarity),
        style: tt.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700, height: 1.3),
      ),
    );
  }
}

class _LatestUnlock extends StatelessWidget {
  const _LatestUnlock({required this.recent, required this.onOpen});

  final List<ForkAwardUnlock> recent;
  final ValueChanged<AchievementEntry> onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toString();
    final latest = recent.first;
    final also = recent.skip(1).take(3).toList();
    return Container(
      decoration: _cardDecoration(cs),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => onOpen(latest.entry),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _heading(context, 'Latest unlock'),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      ForkMedal(
                        key: ValueKey(latest.tier.key),
                        face: latest.tier,
                        earned: true,
                        size: 96,
                        hero: true,
                        playOnceAs: latest.tier.key,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ForkRarityTag(latest.tier.rarity),
                            const SizedBox(height: 6),
                            Text(
                              latest.tier.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.2),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              latest.tier.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${achievementCategoryLabel(l, latest.entry.category)} · '
                              '${DateFormat.yMMMd(locale).format(latest.tier.awardedAt!)}',
                              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (also.isNotEmpty) ...[
            Divider(height: 1, thickness: 1, indent: 14, endIndent: 14, color: cs.onSurface.withValues(alpha: 0.08)),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
                children: [
                  for (var i = 0; i < 3; i++)
                    Expanded(
                      child: i >= also.length
                          ? const SizedBox()
                          : InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => onOpen(also[i].entry),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                child: Row(
                                  children: [
                                    ForkMedal(face: also[i].tier, earned: true, size: 34),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            also[i].tier.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: tt.bodySmall?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                                          ),
                                          Text(
                                            DateFormat.MMMd(locale).format(also[i].tier.awardedAt!),
                                            maxLines: 1,
                                            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Collection extends StatelessWidget {
  const _Collection({required this.catalogue});

  final AchievementCatalogue catalogue;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toString();
    final byRarity = forkAwardsByRarity(catalogue.achievements);
    final tallest = byRarity.values.fold<int>(1, (m, r) => math.max(m, r.total));
    // One coin a tier; the step shrinks when a rarity holds many so the
    // tallest stack fits, and every stack shares one floor.
    final step = math.min(3.9, 116 / tallest);
    final share = catalogue.totalAvailable == 0 ? 0.0 : catalogue.totalEarned / catalogue.totalAvailable;
    return Container(
      decoration: _cardDecoration(cs),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(
            context,
            'Collection',
            trailing: Text(
              '${NumberFormat.percentPattern(locale).format(share)} of every tier',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${catalogue.totalEarned}',
                style: tt.displaySmall?.copyWith(fontWeight: FontWeight.w700, height: 1),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'of ${catalogue.totalAvailable} tiers earned',
                  style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final r in AchievementRarity.values) ...[
                Expanded(
                  child: _RarityColumn(
                    rarity: r,
                    label: achievementRarityLabel(l, r),
                    earned: byRarity[r]!.earned,
                    total: byRarity[r]!.total,
                    step: step,
                    tallest: tallest,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _RarityColumn extends StatelessWidget {
  const _RarityColumn({
    required this.rarity,
    required this.label,
    required this.earned,
    required this.total,
    required this.step,
    required this.tallest,
  });

  final AchievementRarity rarity;
  final String label;
  final int earned;
  final int total;
  final double step;
  final int tallest;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final color = achievementRarityColor(rarity);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: _CoinStack(
            rarity: rarity,
            earned: earned,
            total: total,
            step: step,
            tallest: tallest,
            ghost: cs.onSurface.withValues(alpha: 0.18),
          ),
        ),
        // The shelf the stacks stand on, one line across the four.
        Container(height: 1, color: cs.onSurface.withValues(alpha: 0.1)),
        const SizedBox(height: 6),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tt.bodySmall?.copyWith(color: color, fontWeight: FontWeight.w700),
        ),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$earned',
                style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700),
              ),
              TextSpan(text: ' / $total'),
            ],
          ),
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ],
    );
  }
}

class _Closest extends StatelessWidget {
  const _Closest({required this.entries, required this.inProgress, required this.onOpen, required this.onAll});

  final List<AchievementEntry> entries;
  final int inProgress;
  final ValueChanged<AchievementEntry> onOpen;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toString();
    return Container(
      decoration: _cardDecoration(cs),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 4, 0),
            child: _heading(
              context,
              'Closest to unlocking',
              trailing: TextButton(
                onPressed: onAll,
                style: TextButton.styleFrom(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(
                  '${l.achievementsFilterInProgress} $inProgress',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          for (final (i, e) in entries.indexed) ...[
            if (i > 0)
              Divider(height: 1, thickness: 1, indent: 14, endIndent: 14, color: cs.onSurface.withValues(alpha: 0.08)),
            InkWell(
              onTap: () => onOpen(e),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Row(
                  children: [
                    ForkMedal(face: e.nextUnearned!, earned: false, progress: e.nextUnearned!.progress, size: 48),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  e.nextUnearned!.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              const SizedBox(width: 6),
                              ForkRarityTag(e.nextUnearned!.rarity),
                            ],
                          ),
                          const SizedBox(height: 6),
                          _Bar(value: e.nextUnearned!.progress!),
                          const SizedBox(height: 4),
                          Text(
                            '${forkAwardsToGo(e.nextUnearned!, e.unit, locale)} · '
                            '${achievementProgressText(l, e.nextUnearned!, e.unit, locale)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.value, this.height = 4});

  final double value;
  final double height;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: LinearProgressIndicator(
        value: value,
        minHeight: height,
        color: cs.primary,
        backgroundColor: cs.onSurface.withValues(alpha: 0.08),
      ),
    );
  }
}

/// All · Earned · In progress · Locked, the count over each name.
class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.all, required this.counts, required this.selected, required this.onChanged});

  final int all;
  final Map<AchievementBucket, int> counts;
  final AchievementBucket? selected;
  final ValueChanged<AchievementBucket?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return ForkSegmented<AchievementBucket?>(
      countAbove: true,
      segments: [
        ForkSegment(null, l.achievementsFilterAll, count: all),
        ForkSegment(AchievementBucket.earned, l.achievementsFilterEarned, count: counts[AchievementBucket.earned]!),
        ForkSegment(
          AchievementBucket.inProgress,
          l.achievementsFilterInProgress,
          count: counts[AchievementBucket.inProgress]!,
        ),
        ForkSegment(AchievementBucket.locked, l.achievementsFilterLocked, count: counts[AchievementBucket.locked]!),
      ],
      selected: selected,
      onChanged: onChanged,
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.category,
    required this.earned,
    required this.total,
    required this.entries,
    required this.open,
    required this.onToggle,
    required this.onOpen,
  });

  final String category;
  final int earned;
  final int total;
  final List<AchievementEntry> entries;
  final bool open;
  final VoidCallback onToggle;
  final ValueChanged<AchievementEntry> onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final done = total > 0 && earned == total;
    final rows = <List<AchievementEntry>>[
      for (var i = 0; i < entries.length; i += 3) entries.sublist(i, math.min(i + 3, entries.length)),
    ];
    return Container(
      decoration: _cardDecoration(cs),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: cs.onSurface.withValues(alpha: 0.12)),
                    ),
                    child: Icon(_categoryIcon(category), size: 16, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(width: 10),
                  // The name takes the room it needs; the bar keeps its end.
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            achievementCategoryLabel(l, category),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(5),
                            color: done ? cs.primary.withValues(alpha: 0.18) : cs.onSurface.withValues(alpha: 0.07),
                          ),
                          child: Text(
                            '$earned / $total',
                            style: tt.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: done ? cs.primary : cs.onSurfaceVariant,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!done && total > 0) SizedBox(width: 54, child: _Bar(value: earned / total)),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: open ? 0 : -0.25,
                    duration: const Duration(milliseconds: 150),
                    child: Icon(Icons.expand_more_rounded, size: 20, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
              child: Column(
                children: [
                  for (final row in rows)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < 3; i++)
                          Expanded(
                            child: i < row.length
                                ? _MedalCell(entry: row[i], onTap: () => onOpen(row[i]))
                                : const _Shelf(child: SizedBox(height: 78)),
                          ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The line a medal stands on; side by side they make one shelf.
class _Shelf extends StatelessWidget {
  const _Shelf({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: cs.onSurface.withValues(alpha: 0.10))),
        ),
        alignment: Alignment.bottomCenter,
        child: child,
      ),
    );
  }
}

class _MedalCell extends StatelessWidget {
  const _MedalCell({required this.entry, required this.onTap});

  final AchievementEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toString();
    final face = entry.face;
    final next = entry.nextUnearned;
    final secret = face.lockedSecret;
    final String subtitle;
    if (secret) {
      subtitle = 'Keep reading';
    } else if (entry.isSet && entry.earnedCount > 0) {
      subtitle = l.achievementsTierOf(entry.earnedCount, entry.tiers.length);
    } else if (face.earned && face.awardedAt != null) {
      subtitle = DateFormat.yMMMd(locale).format(face.awardedAt!);
    } else if (next != null && next.threshold != null && (next.currentProgress ?? 0) > 0) {
      subtitle = achievementProgressText(l, next, entry.unit, locale);
    } else {
      subtitle = 'Not started';
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Column(
        children: [
          // One height for every slot, ring or not, so the shelf runs straight.
          _Shelf(
            child: SizedBox(
              height: 78,
              child: Center(
                child: ForkMedal(
                  face: face,
                  earned: entry.highestEarned != null,
                  progress: entry.complete || secret ? null : next?.progress,
                  size: 78,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          // Pips for a tier set; the same space otherwise, so names line up.
          SizedBox(
            height: 6,
            child: entry.isSet
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final (i, t) in entry.tiers.indexed) ...[
                        if (i > 0) const SizedBox(width: 3),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(2),
                            color: t.earned ? cs.primary : cs.onSurface.withValues(alpha: 0.12),
                          ),
                        ),
                      ],
                    ],
                  )
                : null,
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              secret ? l.achievementsSecretName : face.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: tt.bodySmall?.copyWith(fontSize: 13, fontWeight: FontWeight.w600, height: 1.2),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// BookOrbit's coin stack: a coin for every tier of a rarity, the earned ones
/// struck in its metal from the floor up, the rest dashed outlines above.
class _CoinStack extends StatelessWidget {
  const _CoinStack({
    required this.rarity,
    required this.earned,
    required this.total,
    required this.step,
    required this.tallest,
    required this.ghost,
  });

  final AchievementRarity rarity;
  final int earned;
  final int total;
  final double step;
  final int tallest;
  final Color ghost;

  // BookOrbit's coins, 60 by 17, in a box just wider than one, drawn to the
  // column's full width.
  static const _width = 64.0;
  static const _rx = 30.0;
  static const _ry = 8.5;

  @override
  Widget build(BuildContext context) {
    final base = (tallest * step).ceilToDouble() + _ry + 6;
    final height = base + _ry + 4;
    // As wide as the column, up to about BookOrbit's desktop size, so a
    // tablet or landscape column doesn't grow a stack taller than the screen.
    return LayoutBuilder(
      builder: (context, box) {
        final width = math.min(box.maxWidth, 96.0);
        return SizedBox(
          width: width,
          height: height * width / _width,
          child: CustomPaint(
            painter: _CoinStackPainter(
              metal: _metal(rarity),
              earned: earned,
              total: total,
              step: step,
              base: base,
              ghost: ghost,
            ),
          ),
        );
      },
    );
  }
}

class _CoinStackPainter extends CustomPainter {
  const _CoinStackPainter({
    required this.metal,
    required this.earned,
    required this.total,
    required this.step,
    required this.base,
    required this.ghost,
  });

  final ({Color shadow, Color body, Color highlight}) metal;
  final int earned;
  final int total;
  final double step;
  final double base;
  final Color ghost;

  @override
  void paint(Canvas canvas, Size size) {
    const w = _CoinStack._width, rx = _CoinStack._rx, ry = _CoinStack._ry, cx = w / 2;
    canvas.save();
    canvas.scale(size.width / w);
    Rect oval(double y) => Rect.fromCenter(center: Offset(cx, y), width: rx * 2, height: ry * 2);

    // The tiers still to earn, dashed, above the earned ones.
    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = ghost;
    for (var i = earned; i < total; i++) {
      final ring = Path()..addOval(oval(base - i * step));
      for (final metric in ring.computeMetrics()) {
        for (var d = 0.0; d < metric.length; d += 4.4) {
          canvas.drawPath(metric.extractPath(d, math.min(d + 2, metric.length)), dash);
        }
      }
    }

    // The earned coins from the floor up, each with its milled edge.
    final edge = Paint()
      ..shader = LinearGradient(
        colors: [metal.shadow, metal.highlight, metal.shadow],
        stops: const [0, 0.45, 1],
      ).createShader(const Rect.fromLTWH(cx - rx, 0, rx * 2, 1));
    final face = Paint()
      ..shader = LinearGradient(
        colors: [metal.shadow, metal.highlight, metal.body],
        stops: const [0, 0.47, 1],
      ).createShader(const Rect.fromLTWH(cx - rx, 0, rx * 2, 1));
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = metal.shadow;
    for (var i = 0; i < earned; i++) {
      final y = base - i * step;
      final side = Path()
        ..moveTo(cx - rx, y)
        ..lineTo(cx - rx, y + 3)
        ..arcTo(oval(y + 3), math.pi, -math.pi, false)
        ..lineTo(cx + rx, y)
        ..close();
      canvas.drawPath(side, edge);
      canvas.drawOval(oval(y), face);
      canvas.drawOval(oval(y), rim);
    }
    if (earned > 0) {
      final top = base - (earned - 1) * step;
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, top), width: (rx - 6) * 2, height: (ry - 2.2) * 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = metal.highlight.withValues(alpha: 0.7),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CoinStackPainter old) =>
      old.metal != metal ||
      old.earned != earned ||
      old.total != total ||
      old.step != step ||
      old.base != base ||
      old.ghost != ghost;
}

// ─── The medal ─────────────────────────────────────────────────────────

/// BookOrbit's metals: shadow, body and highlight for each rarity.
({Color shadow, Color body, Color highlight}) _metal(AchievementRarity r) => switch (r) {
  AchievementRarity.common => (
    shadow: const Color(0xFF5A564E),
    body: const Color(0xFFAAA498),
    highlight: const Color(0xFFEBE7DE),
  ),
  AchievementRarity.rare => (
    shadow: const Color(0xFF2D5A7E),
    body: const Color(0xFF74A8D4),
    highlight: const Color(0xFFD9ECFA),
  ),
  AchievementRarity.epic => (
    shadow: const Color(0xFF583C83),
    body: const Color(0xFF967DDA),
    highlight: const Color(0xFFE6D4F7),
  ),
  AchievementRarity.legendary => (
    shadow: const Color(0xFF8A6911),
    body: const Color(0xFFE8C25A),
    highlight: const Color(0xFFFFF4C6),
  ),
};

/// The outline, in BookOrbit's 100-unit box: rarity shows in the silhouette
/// as well as the metal. Common and rare are coins, epic an eight-lobed
/// rosette, legendary a 24-lobed seal.
Path _medalShape(AchievementRarity r) {
  Path lobes(int count, double inner, double outer) {
    Offset polar(double radius, double a) => Offset(50 + radius * math.cos(a), 50 + radius * math.sin(a));
    final step = 2 * math.pi / count;
    const start = -math.pi / 2;
    final first = polar(inner, start);
    final path = Path()..moveTo(first.dx, first.dy);
    for (var i = 0; i < count; i++) {
      final a = start + i * step;
      final c = polar(outer, a + step / 2);
      final end = polar(inner, a + step);
      path.quadraticBezierTo(c.dx, c.dy, end.dx, end.dy);
    }
    return path..close();
  }

  Path circle(double radius) => Path()..addOval(Rect.fromCircle(center: const Offset(50, 50), radius: radius));
  return switch (r) {
    AchievementRarity.common => circle(46),
    AchievementRarity.rare => circle(46.5),
    AchievementRarity.epic => lobes(8, 41.2, 53.2),
    AchievementRarity.legendary => lobes(24, 43, 50.6),
  };
}

/// An award medal drawn as BookOrbit draws it: a struck medal in its
/// rarity's metal and shape when earned, a blank of the same shape when not,
/// with a ring on the face for how close it is.
///
/// A [hero] medal (the latest unlock and the sheet) also sits in a soft glow,
/// and when it first shows, for ten seconds, a highlight sweeps across it
/// every few seconds while sparks twinkle round it; then everything rests. A
/// tap plays it again. Reduce motion keeps the sparks still and skips the
/// sweep.
class ForkMedal extends StatefulWidget {
  const ForkMedal({
    super.key,
    required this.face,
    required this.earned,
    this.progress,
    this.size = 54,
    this.hero = false,
    this.playOnceAs,
  });

  final Achievement face;
  final bool earned;
  final double? progress;
  final double size;
  final bool hero;

  /// When set, a hero plays its intro only the first time a medal with this
  /// name shows while the app runs, so scrolling back or switching panes
  /// doesn't play it again. A tap still does.
  final String? playOnceAs;

  @override
  State<ForkMedal> createState() => _ForkMedalState();
}

class _ForkMedalState extends State<ForkMedal> with TickerProviderStateMixin {
  // Ten seconds of motion: a 1.6 s sweep every 2.4 s from 0.4 s, and each
  // spark twinkling 2.8 s cycles from its own delay, as many as fit.
  static const _total = 10.0;

  /// Heroes whose intro has played, by [ForkMedal.playOnceAs].
  static final _played = <String>{};

  AnimationController? _motion;

  /// Whether this medal has shown, so motion allowed later starts at rest.
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(ForkMedal old) {
    super.didUpdateWidget(old);
    if (old.hero != widget.hero || old.earned != widget.earned) _syncMotion();
  }

  /// Keeps a controller only while this is an earned hero and motion is
  /// allowed. The intro plays on first show (once per [ForkMedal.playOnceAs]);
  /// a controller made later, say after reduce motion is turned off, starts
  /// at rest.
  void _syncMotion() {
    final wanted = widget.hero && widget.earned && !MediaQuery.disableAnimationsOf(context);
    if (!wanted) {
      _motion?.dispose();
      _motion = null;
    } else if (_motion == null) {
      final motion = AnimationController(vsync: this, duration: const Duration(milliseconds: 10000));
      final name = widget.playOnceAs;
      if (!_shown && (name == null || _played.add(name))) {
        motion.forward();
      } else {
        motion.value = 1;
      }
      _motion = motion;
    }
    _shown = true;
  }

  void _replay() => _motion?.forward(from: 0);

  @override
  void dispose() {
    _motion?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final size = widget.size;
    final face = widget.face;
    final metal = _metal(face.rarity);
    final secret = face.lockedSecret;
    final earned = widget.earned;
    final unit = size / 108;
    final motion = _motion;

    final painted = CustomPaint(
      size: Size.square(size),
      painter: _MedalPainter(
        rarity: face.rarity,
        earned: earned,
        progress: widget.progress,
        blank: cs.onSurface.withValues(alpha: dark ? 0.06 : 0.05),
        blankEdge: cs.onSurface.withValues(alpha: dark ? 0.16 : 0.15),
        blankLow: cs.onSurface.withValues(alpha: dark ? 0.03 : 0.03),
        blankHigh: cs.onSurface.withValues(alpha: dark ? 0.09 : 0.08),
        castShadow: widget.hero && earned ? Colors.black.withValues(alpha: dark ? 0.55 : 0.22) : null,
        secret: secret,
      ),
    );

    // The glyph, struck into the face: a highlight copy just below, the
    // shadow-tone one on top. Blank medals show it faint.
    final Widget glyph;
    if (secret) {
      glyph = Text(
        '?',
        style: TextStyle(
          fontFamily: 'serif',
          fontSize: 31 * unit,
          height: 1,
          fontWeight: FontWeight.w700,
          color: cs.onSurfaceVariant.withValues(alpha: 0.62),
        ),
      );
    } else if (earned) {
      final icon = achievementIcon(face.iconName);
      glyph = Stack(
        alignment: Alignment.center,
        children: [
          Transform.translate(
            offset: Offset(0, 0.9 * unit),
            child: Icon(icon, size: 38 * unit, color: metal.highlight.withValues(alpha: 0.75)),
          ),
          Icon(icon, size: 38 * unit, color: metal.shadow),
        ],
      );
    } else {
      glyph = Icon(achievementIcon(face.iconName), size: 36 * unit, color: cs.onSurfaceVariant.withValues(alpha: 0.5));
    }

    final medal = SizedBox.square(
      dimension: size,
      child: Stack(alignment: Alignment.center, children: [painted, glyph]),
    );
    if (!widget.hero) return medal;

    // The still medal is drawn once into its own layer; only the sweep over
    // it (above the glyph, as BookOrbit has it) and the sparks repaint.
    Widget struck = RepaintBoundary(child: medal);
    if (motion != null) {
      struck = GestureDetector(
        // A tap on the medal plays it again; around it, taps fall through.
        excludeFromSemantics: true,
        onTap: _replay,
        child: Stack(
          children: [
            struck,
            IgnorePointer(
              child: CustomPaint(
                size: Size.square(size),
                painter: _SweepPainter(rarity: face.rarity, motion: motion),
              ),
            ),
          ],
        ),
      );
    }

    // Hero: a room round the medal for the glow and the sparks.
    final box = size * 1.14;
    final hero = SizedBox.square(
      dimension: box,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    metal.body.withValues(alpha: earned ? 0.34 : 0.12),
                    metal.body.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          struck,
          if (earned)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _SparksPainter(color: dark ? metal.highlight : metal.body, motion: motion, seconds: _total),
                ),
              ),
            ),
        ],
      ),
    );
    // Kept apart, so the card it sits in doesn't repaint with it.
    return RepaintBoundary(child: hero);
  }
}

class _MedalPainter extends CustomPainter {
  _MedalPainter({
    required this.rarity,
    required this.earned,
    required this.progress,
    required this.blank,
    required this.blankEdge,
    required this.blankLow,
    required this.blankHigh,
    required this.castShadow,
    required this.secret,
  });

  final AchievementRarity rarity;
  final bool earned;
  final double? progress;
  final Color blank, blankEdge, blankLow, blankHigh;
  final Color? castShadow;
  final bool secret;

  static const _beadRadius = 42.6;
  static const _ringRadius = 38.6;

  @override
  void paint(Canvas canvas, Size size) {
    // BookOrbit's box runs -4…104 so the lobes have room.
    canvas.save();
    canvas.scale(size.width / 108);
    canvas.translate(4, 4);
    final shape = _medalShape(rarity);
    final m = _metal(rarity);
    const c = Offset(50, 50);

    if (earned) {
      if (castShadow != null) {
        canvas.drawPath(
          shape.shift(const Offset(0, 6)),
          Paint()
            ..color = castShadow!
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      }
      canvas.drawPath(
        shape,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: const [0, 0.3, 0.47, 0.64, 1],
            colors: [m.shadow, m.body, m.highlight, m.body, m.shadow],
          ).createShader(const Rect.fromLTRB(8, 6, 92, 94)),
      );
      if (rarity == AchievementRarity.rare) _beads(canvas, m.highlight.withValues(alpha: 0.55));
      canvas.drawCircle(
        c,
        35.5,
        Paint()
          ..shader = RadialGradient(
            colors: [m.highlight, m.body, m.shadow],
            stops: const [0, 0.42, 1],
          ).createShader(Rect.fromCircle(center: const Offset(40, 34), radius: 46)),
      );
      canvas.drawCircle(
        c,
        35.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = m.shadow.withValues(alpha: 0.9),
      );
      canvas.drawCircle(
        c,
        32.4,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..color = m.highlight.withValues(alpha: 0.5),
      );
    } else {
      canvas.drawPath(shape, Paint()..color = blank);
      canvas.drawPath(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = blankEdge,
      );
      if (rarity == AchievementRarity.rare) _beads(canvas, blankEdge);
      canvas.drawCircle(
        c,
        35.5,
        Paint()
          ..shader = RadialGradient(
            colors: [blankLow, blankHigh],
          ).createShader(Rect.fromCircle(center: const Offset(50, 70), radius: 44)),
      );
      canvas.drawCircle(
        c,
        35.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = blankEdge,
      );
      if (secret) _dashedRing(canvas, 31, blankEdge);
      final p = progress;
      if (p != null && p > 0) {
        final ring = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round;
        canvas.drawCircle(c, _ringRadius, ring..color = blankEdge);
        canvas.drawArc(
          Rect.fromCircle(center: c, radius: _ringRadius),
          -math.pi / 2,
          2 * math.pi * p.clamp(0.0, 1.0),
          false,
          ring..color = m.body,
        );
      }
    }
    canvas.restore();
  }

  /// Rare's ring of 36 beads inside the rim.
  void _beads(Canvas canvas, Color color) {
    final dot = Paint()..color = color;
    for (var i = 0; i < 36; i++) {
      final a = 2 * math.pi * i / 36;
      canvas.drawCircle(Offset(50 + _beadRadius * math.cos(a), 50 + _beadRadius * math.sin(a)), 1.25, dot);
    }
  }

  /// A secret's dashed inner ring: 2.4 on, 3.2 off, as BookOrbit's.
  void _dashedRing(Canvas canvas, double radius, Color color) {
    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = color;
    final rect = Rect.fromCircle(center: const Offset(50, 50), radius: radius);
    final count = (2 * math.pi * radius / 5.6).floor();
    for (var i = 0; i < count; i++) {
      canvas.drawArc(rect, 2 * math.pi * i / count, 2.4 / radius, false, dash);
    }
  }

  @override
  bool shouldRepaint(_MedalPainter old) =>
      old.rarity != rarity ||
      old.earned != earned ||
      old.progress != progress ||
      old.blank != blank ||
      old.blankEdge != blankEdge ||
      old.blankLow != blankLow ||
      old.blankHigh != blankHigh ||
      old.castShadow != castShadow ||
      old.secret != secret;
}

/// The highlight that sweeps across an earned hero: a soft white band
/// tilted 22°, clipped to the medal, a 1.6 s pass every 2.4 s from 0.4 s,
/// only whole passes.
class _SweepPainter extends CustomPainter {
  _SweepPainter({required this.rarity, required this.motion}) : super(repaint: motion);

  final AchievementRarity rarity;
  final Animation<double> motion;

  @override
  void paint(Canvas canvas, Size size) {
    const total = _ForkMedalState._total;
    final s = motion.value * total - 0.4;
    if (s <= 0) return;
    final within = s % 2.4;
    if (within >= 1.6 || s - within + 1.6 > total - 0.4) return;
    final x = Curves.easeInOut.transform(within / 1.6) * 150;
    canvas.save();
    canvas.scale(size.width / 108);
    canvas.translate(4, 4);
    canvas.clipPath(_medalShape(rarity));
    canvas.translate(x, 0);
    canvas.translate(50, 50);
    canvas.rotate(22 * math.pi / 180);
    canvas.translate(-50, -50);
    const band = Rect.fromLTWH(-40, -20, 26, 140);
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.5),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(band),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SweepPainter old) => old.rarity != rarity || old.motion != motion;
}

/// Seven four-pointed sparks in fixed places round a hero medal; each
/// twinkles until the run ends, then they rest. Without motion they
/// stay put, faint.
class _SparksPainter extends CustomPainter {
  _SparksPainter({required this.color, required this.motion, required this.seconds}) : super(repaint: motion);

  final Color color;
  final Animation<double>? motion;
  final double seconds;

  // Left and top as a share of the box, size in units of a 118 box, delay in s.
  static const _sparks = [
    (4.0, 14.0, 18.0, 0.0),
    (84.0, 4.0, 12.0, 0.7),
    (92.0, 52.0, 16.0, 1.4),
    (-2.0, 66.0, 11.0, 2.1),
    (72.0, 88.0, 13.0, 0.4),
    (26.0, -4.0, 10.0, 1.8),
    (50.0, 96.0, 8.0, 2.6),
  ];

  static final Path _star = Path()
    ..moveTo(5, 0)
    ..cubicTo(5.3, 3.4, 6.6, 4.7, 10, 5)
    ..cubicTo(6.6, 5.3, 5.3, 6.6, 5, 10)
    ..cubicTo(4.7, 6.6, 3.4, 5.3, 0, 5)
    ..cubicTo(3.4, 4.7, 4.7, 3.4, 5, 0)
    ..close();

  /// The twinkle at [p] through one 2.8 s cycle: opacity, scale, turn.
  static (double, double, double) _frame(double p) {
    double lerp(double a, double b, double t) => a + (b - a) * Curves.easeInOut.transform(t);
    if (p < 0.45) return (lerp(0, 1, p / 0.45), lerp(0.4, 1, p / 0.45), lerp(0, 45, p / 0.45));
    if (p < 0.7) {
      final t = (p - 0.45) / 0.25;
      return (lerp(1, 0.2, t), lerp(1, 0.7, t), lerp(45, 70, t));
    }
    final t = (p - 0.7) / 0.3;
    return (lerp(0.2, 0, t), lerp(0.7, 0.4, t), lerp(70, 0, t));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 118;
    final paint = Paint();
    final m = motion;
    for (final (x, y, px, delay) in _sparks) {
      double opacity, grow, turn;
      if (m == null) {
        (opacity, grow, turn) = (0.7, 1.0, 0.0);
      } else {
        final s = m.value * seconds - delay;
        // As many whole twinkles as fit in the run.
        if (s <= 0 || s >= ((seconds - delay) / 2.8).floor() * 2.8) continue;
        (opacity, grow, turn) = _frame((s % 2.8) / 2.8);
      }
      if (opacity <= 0.01) continue;
      final side = px * scale;
      canvas.save();
      canvas.translate(size.width * x / 100 + side / 2, size.height * y / 100 + side / 2);
      canvas.rotate(turn * math.pi / 180);
      canvas.scale(grow * side / 10);
      canvas.translate(-5, -5);
      canvas.drawPath(_star, paint..color = color.withValues(alpha: opacity));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_SparksPainter old) => old.color != color || old.motion != motion;
}

// ─── The sheet ─────────────────────────────────────────────────────────

/// A medal's details: its whole tier ladder with dates, progress on the next
/// rung and how to get it.
class ForkAwardSheet extends StatelessWidget {
  const ForkAwardSheet({super.key, required this.entry, this.hint});

  final AchievementEntry entry;
  final AchievementHint? hint;

  static Future<void> show(BuildContext context, AchievementEntry entry, AchievementHint? hint) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(10))),
        builder: (_) => ForkAwardSheet(entry: entry, hint: hint),
      );

  void _openBook(BuildContext context, int id) {
    Navigator.pop(context);
    showBookDetailSheet(context, '$id');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toString();
    final face = entry.face;
    final secret = face.lockedSecret;
    final next = entry.nextUnearned;
    final hintView = hint == null || secret ? null : achievementHintText(l, hint!, locale);
    final earned = entry.highestEarned != null;
    final subtitle = [
      achievementCategoryLabel(l, entry.category),
      if (entry.isSet) l.achievementsTierOf(entry.earnedCount, entry.tiers.length).toLowerCase(),
      if (!entry.isSet && face.earned && face.awardedAt != null) DateFormat.yMMMd(locale).format(face.awardedAt!),
    ].join(' · ');

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: entry.isSet || hintView != null ? 0.62 : 0.45,
      minChildSize: 0.3,
      maxChildSize: 0.95,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: cs.onSurface.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          // The medal centred, its name and details centred under it.
          Center(
            child: ForkMedal(
              face: face,
              earned: earned,
              progress: earned || secret ? null : next?.progress,
              size: 132,
              hero: true,
            ),
          ),
          const SizedBox(height: 14),
          if (!secret) Center(child: ForkRarityTag(face.rarity)),
          const SizedBox(height: 8),
          Text(
            secret ? l.achievementsSecretName : face.name,
            textAlign: TextAlign.center,
            style: tt.titleLarge?.copyWith(fontSize: 20, fontWeight: FontWeight.w700, height: 1.2),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          Text(
            secret ? l.achievementsSecretHint : (entry.isSet && next != null ? next.description : face.description),
            textAlign: TextAlign.center,
            style: tt.bodyLarge?.copyWith(fontSize: 15, color: cs.onSurfaceVariant),
          ),
          if (face.earned && face.contextBookTitle != null)
            Align(
              alignment: Alignment.center,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: face.contextBookId == null ? null : () => _openBook(context, face.contextBookId!),
                icon: const Icon(Icons.menu_book_rounded, size: 16),
                label: Text(l.achievementsWhileReading(face.contextBookTitle!)),
              ),
            ),
          if (entry.isSet) ...[
            const SizedBox(height: 16),
            _ladder(context, l, locale),
          ] else if (!secret && !face.earned && face.progress != null) ...[
            const SizedBox(height: 16),
            _Bar(value: face.progress!, height: 6),
            const SizedBox(height: 6),
            Text(
              achievementProgressText(l, face, null, locale),
              textAlign: TextAlign.center,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          if (hintView != null) ...[
            const SizedBox(height: 18),
            _heading(context, l.achievementsHowToGetIt),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        hintView.blocked ? Icons.info_outline_rounded : Icons.lightbulb_outline_rounded,
                        size: 18,
                        color: hintView.blocked ? cs.onSurfaceVariant : cs.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(hintView.text, style: tt.bodyMedium)),
                    ],
                  ),
                  if (hintView.note != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 28, top: 4),
                      child: Text(hintView.note!, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ),
                  for (final b in hint!.books)
                    Padding(
                      padding: const EdgeInsets.only(left: 18, top: 4),
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () => _openBook(context, b.id),
                        icon: const Icon(Icons.menu_book_rounded, size: 16),
                        label: Text(
                          b.title ?? l.achievementsHintUntitledBook,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _ladder(BuildContext context, AppLocalizations l, String locale) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final next = entry.nextUnearned;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.onSurface.withValues(alpha: 0.10)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, t) in entry.tiers.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: cs.onSurface.withValues(alpha: 0.08)),
            Container(
              color: identical(t, next) ? cs.primary.withValues(alpha: 0.07) : null,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  ForkMedal(face: t, earned: t.earned, size: 34),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.name, style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                        Text(
                          t.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        if (identical(t, next) && t.progress != null) ...[
                          const SizedBox(height: 6),
                          _Bar(value: t.progress!),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    t.earned && t.awardedAt != null
                        ? DateFormat.yMMMd(locale).format(t.awardedAt!)
                        : identical(t, next) && t.progress != null
                        ? achievementProgressText(l, t, entry.unit, locale)
                        : achievementRarityLabel(l, t.rarity),
                    textAlign: TextAlign.end,
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
