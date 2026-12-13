// Fork-owned: the Lectern settings page and its row on the Settings home.
// Every setting only this fork has goes here, so Settings itself keeps one
// hook line. Built on upstream's SettingsPage and SettingsGroup so it looks
// like every other settings page. See FORK_NOTES.md.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../providers/library_provider.dart';
import '../../services/fork/library_snapshot.dart';
import '../../services/fork/offline_library_cache.dart';
import '../../services/fork/offline_library_cache_model.dart';
import '../../services/fork/fork_settings.dart';
import '../../services/fork/haptics.dart';
import '../../services/fork/unattended_policy.dart';
import '../../utils/app_platform.dart';
import '../settings_search.dart';
import '../settings_tiles.dart';
import 'choice_tile.dart';
import 'notification_settings_screen.dart';
import 'tts_settings_screen.dart';
import 'watchlist_settings.dart';

export 'lectern_search.dart' show forkOpenLectern;

/// The Lectern row on the Settings home, with the gap the rows around it use.
class ForkLecternSectionTile extends StatelessWidget {
  const ForkLecternSectionTile({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Tertiary marks the row as this build's without a colour of its own,
    // so it follows every theme.
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Theme(
        data: theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(
            primary: theme.colorScheme.tertiary,
          ),
        ),
        child: SettingsSectionTile(
          icon: Icons.import_contacts_rounded,
          title: forkLecternTitle,
          summary: 'Covers, offline, notifications, haptics, read aloud',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const ForkSettingsScreen()),
          ),
        ),
      ),
    );
  }
}

const forkLecternTitle = 'Lectern';

class ForkSettingsScreen extends StatefulWidget {
  const ForkSettingsScreen({super.key, this.highlight});

  /// A row's title to scroll to and pulse once the page is in (a Settings
  /// search result).
  final String? highlight;

  @override
  State<ForkSettingsScreen> createState() => _ForkSettingsScreenState();
}

class _ForkSettingsScreenState extends State<ForkSettingsScreen> {
  /// Whether the phone can play Light and Strong (null until known, or off
  /// Android).
  bool? _levelsSupported;

  @override
  void initState() {
    super.initState();
    ForkHaptics.levelsSupported().then((v) {
      if (mounted) setState(() => _levelsSupported = v);
    });
    final title = widget.highlight;
    // The same wait as upstream's sections: the page's slide-in has ended.
    if (title != null) {
      Future.delayed(const Duration(milliseconds: 450), () {
        if (mounted) {
          highlightSettingInSection(sectionContext: context, title: title);
        }
      });
    }
  }

  static String _clock(BuildContext context, int minutes) =>
      TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60).format(context);

  Future<void> _pickNightTime({required bool start}) async {
    final current = start
        ? ForkSettings.unattendedNightStart
        : ForkSettings.unattendedNightEnd;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (picked == null) return;
    final m = picked.hour * 60 + picked.minute;
    await ForkSettings.setUnattendedNightHours(
      start ? m : ForkSettings.unattendedNightStart,
      start ? ForkSettings.unattendedNightEnd : m,
    );
    if (mounted) setState(() {});
  }

  /// On: the download starts shortly. Off: it stops and everything it
  /// saved for this account goes, covers it fetched included.
  Future<void> _setCacheLibraryOffline(BuildContext context, bool on) async {
    ForkHaptics.toggle(on);
    final lib = context.read<LibraryProvider>();
    final scope = ForkLibrarySnapshot.currentScope;
    await ForkSettings.setCacheLibraryOffline(on);
    if (on) {
      lib.forkStartOfflineCache();
    } else {
      unawaited(ForkOfflineLibraryCache.instance.turnOff(scope));
    }
    if (mounted) setState(() {});
  }

  /// A switch row that plays the toggle haptic, saves, then redraws.
  Widget _switch({
    required String title,
    required String subtitle,
    required bool value,
    required Future<void> Function(bool) save,
    bool buzz = true,
  }) => SettingsSwitchTile(
    title: title,
    subtitle: subtitle,
    value: value,
    onChanged: (v) async {
      if (buzz) ForkHaptics.toggle(v);
      await save(v);
      if (mounted) setState(() {});
    },
  );

  @override
  Widget build(BuildContext context) {
    final isBookOrbit = context.watch<AuthProvider>().isBookOrbit;
    return SettingsPage(
      title: forkLecternTitle,
      child: Column(
        children: [
          _libraryGroup(),
          // The library snapshot's condition (`forkSnapshotOn`): BookOrbit
          // phones.
          if (isBookOrbit && !AppPlatform.lacksPhonePlugins)
            _offlineGroup(context),
          _awayGroup(context),
          _hapticsGroup(context),
          SettingsGroup(
            label: 'Features',
            children: [
              if (isBookOrbit && AppPlatform.isAndroid && !AppPlatform.isTv)
                const ForkNotificationSettingsTile(),
              if (isBookOrbit) const WatchlistSettingsTile(),
              const ForkTtsSettingsTile(),
            ],
          ),
        ],
      ),
    );
  }

  Widget _libraryGroup() => SettingsGroup(
    label: 'Library',
    children: [
      _switch(
        title: "Show each book's own cover shape",
        subtitle: ForkSettings.ownCoverShapes
            ? 'Ebooks portrait, audiobooks square'
            : "Every cover follows the library's shape",
        value: ForkSettings.ownCoverShapes,
        save: ForkSettings.setOwnCoverShapes,
      ),
      _switch(
        title: 'Display single-book series as individual books',
        subtitle: ForkSettings.singleBookSeriesAsBooks
            ? 'A one-book series shows as the book'
            : 'A one-book series shows as a series',
        value: ForkSettings.singleBookSeriesAsBooks,
        save: ForkSettings.setSingleBookSeriesAsBooks,
      ),
    ],
  );

  /// Cache Library for offline viewing (BookOrbit phones), its subtitle the
  /// download's progress and size. Disabled while turning off removes.
  Widget _offlineGroup(BuildContext context) => SettingsGroup(
    label: 'Offline',
    children: [
      ValueListenableBuilder<ForkOfflineCacheStatus>(
        valueListenable: ForkOfflineLibraryCache.instance.status,
        builder: (context, status, _) => SettingsSwitchTile(
          title: 'Cache Library for offline viewing',
          subtitle: forkOfflineCacheSummary(
            on: ForkSettings.cacheLibraryOffline,
            phase: status.phase,
            done: status.done,
            total: status.total,
            bytes: status.bytes,
          ),
          value: ForkSettings.cacheLibraryOffline,
          onChanged: status.phase == ForkCachePhase.removing
              ? null
              : (v) => _setCacheLibraryOffline(context, v),
        ),
      ),
    ],
  );

  Widget _awayGroup(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final nightOnly = ForkSettings.unattendedNightOnly;
    final allDay =
        ForkSettings.unattendedNightStart == ForkSettings.unattendedNightEnd;
    Widget time(bool start) => _TimeChip(
      label: _clock(
        context,
        start
            ? ForkSettings.unattendedNightStart
            : ForkSettings.unattendedNightEnd,
      ),
      onTap: () => _pickNightTime(start: start),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Its own label, with a moon and a tag, so it reads as playback
        // behaviour beside the Sleep Timer rather than another display switch.
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 8),
          child: Row(
            children: [
              Icon(Icons.bedtime_outlined, size: 16, color: cs.tertiary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Listening while away',
                  style: tt.labelLarge?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.tertiary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'WITH SLEEP TIMER',
                  style: tt.labelSmall?.copyWith(
                    color: cs.tertiary,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        SettingsGroup(
          children: [
            _switch(
              title: 'Ask if still listening',
              subtitle: ForkSettings.stillListeningCheck
                  ? 'Chime and fade, then pause if no reply'
                  : 'Plays on however long you are away',
              value: ForkSettings.stillListeningCheck,
              save: ForkSettings.setStillListeningCheck,
            ),
            _switch(
              title: "Don't finish books while away",
              subtitle: ForkSettings.unattendedEndGuard
                  ? "Pauses before the end if you're away"
                  : "Books can finish while you're away",
              value: ForkSettings.unattendedEndGuard,
              save: ForkSettings.setUnattendedEndGuard,
            ),
            ForkChoiceTile<int>(
              title: 'Away after',
              value:
                  forkUnattendedMinuteChoices.contains(
                    ForkSettings.unattendedMinutes,
                  )
                  ? ForkSettings.unattendedMinutes
                  : forkUnattendedDefaultMinutes,
              choices: forkUnattendedMinuteChoices,
              label: (m) => '$m min',
              onChanged: (m) async {
                await ForkSettings.setUnattendedMinutes(m);
                if (mounted) setState(() {});
              },
            ),
            _switch(
              title: 'Only at night',
              subtitle: !nightOnly
                  ? 'Checks run at any hour'
                  : allDay
                  ? 'Same start and end, so checks run all day'
                  : 'Checks run at night only',
              value: nightOnly,
              save: ForkSettings.setUnattendedNightOnly,
            ),
            if (nightOnly)
              SettingsTile(
                title: 'Night hours',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    time(true),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        'to',
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    time(false),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _hapticsGroup(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final on = ForkHaptics.enabled;
    return SettingsGroup(
      label: 'Haptics',
      children: [
        SettingsSwitchTile(
          title: 'Vibration feedback',
          subtitle: on
              ? 'On taps, switches and swipes'
              : 'No vibration in the app',
          value: on,
          onChanged: (v) async {
            await ForkHaptics.setEnabled(v);
            ForkHaptics.toggle(v);
            if (mounted) setState(() {});
          },
        ),
        if (on) ...[
          // Full width under its label: three segments beside a title would
          // crowd a narrow phone.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _levelsSupported == false
                      ? 'Strength: this phone plays Standard only'
                      : 'Strength',
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                _StrengthPicker(
                  supported: _levelsSupported,
                  onChanged: () {
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
          _switch(
            title: 'Vibrate on taps',
            subtitle: ForkHaptics.taps
                ? 'Buttons, tabs and list rows'
                : 'No vibration on taps',
            value: ForkHaptics.taps,
            save: ForkHaptics.setTaps,
            buzz: false,
          ),
          _switch(
            title: 'Tick while scrolling',
            subtitle: ForkHaptics.homeTicks
                ? 'Each card on the Home shelf'
                : 'The Home shelf scrolls quietly',
            value: ForkHaptics.homeTicks,
            save: ForkHaptics.setHomeTicks,
          ),
          _switch(
            title: 'Bump at the end of a list',
            subtitle: ForkHaptics.edgeBump
                ? 'When a list hits its top or bottom'
                : 'No bump at list ends',
            value: ForkHaptics.edgeBump,
            save: ForkHaptics.setEdgeBump,
          ),
        ],
      ],
    );
  }
}

/// Light, Standard and Strong. Light and Strong turn off on a phone whose
/// motor plays only Standard.
class _StrengthPicker extends StatelessWidget {
  final bool? supported;
  final VoidCallback onChanged;

  const _StrengthPicker({required this.supported, required this.onChanged});

  @override
  Widget build(BuildContext context) => SegmentedButton<ForkHapticLevel>(
    showSelectedIcon: false,
    style: ButtonStyle(
      visualDensity: VisualDensity.compact,
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    segments: [
      ButtonSegment(
        value: ForkHapticLevel.light,
        label: const Text('Light'),
        enabled: supported != false,
      ),
      const ButtonSegment(
        value: ForkHapticLevel.standard,
        label: Text('Standard'),
      ),
      ButtonSegment(
        value: ForkHapticLevel.strong,
        label: const Text('Strong'),
        enabled: supported != false,
      ),
    ],
    selected: {
      supported == false ? ForkHapticLevel.standard : ForkHaptics.level,
    },
    // setLevel takes the level at once, so the tap's own press, played just
    // after, is a sample at it.
    onSelectionChanged: (v) async {
      await ForkHaptics.setLevel(v.first);
      onChanged();
    },
  );
}

/// A night start or end time; tap to pick another.
class _TimeChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _TimeChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ),
    );
  }
}
