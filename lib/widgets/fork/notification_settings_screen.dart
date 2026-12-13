// Fork-owned: Lectern > Notifications (BookOrbit on Android phones), which of
// BookOrbit's notifications the phone shows and how often it checks for them.
// The switches follow BookOrbit's own notification settings and change them.
// The interval is upstream's setting (Settings > Permissions), shown here too,
// where the switches need it. See FORK_NOTES.md.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/auth_provider.dart';
import '../../services/api_service.dart';
import '../../services/episode_notification_service.dart';
import '../../services/fork/haptics.dart';
import '../../services/fork/notification_interval.dart';
import '../../services/fork/phone_notifications.dart';
import '../../services/player_settings.dart';
import '../../services/scoped_prefs.dart';
import '../overlay_toast.dart';
import '../settings_tiles.dart';
import 'choice_tile.dart';

const forkNotificationsTitle = 'Notifications';

class ForkNotificationSettingsTile extends StatelessWidget {
  const ForkNotificationSettingsTile({super.key});

  @override
  Widget build(BuildContext context) => SettingsTile(
    icon: Icons.notifications_outlined,
    title: forkNotificationsTitle,
    subtitle: 'New releases, new books and more on your phone',
    trailing: Icon(
      Icons.chevron_right_rounded,
      color: Theme.of(
        context,
      ).colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
    ),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ForkNotificationSettingsScreen(),
      ),
    ),
  );
}

/// The intervals upstream's dialog offers.
const _intervals = [0, 15, 30, 60, 180, 360, 720, 1440];

String _intervalLabel(int minutes) => switch (minutes) {
  <= 0 => 'Off',
  < 60 => '$minutes min',
  60 => '1 hour',
  _ => '${minutes ~/ 60} hours',
};

class ForkNotificationSettingsScreen extends StatefulWidget {
  const ForkNotificationSettingsScreen({super.key});

  @override
  State<ForkNotificationSettingsScreen> createState() =>
      _ForkNotificationSettingsScreenState();
}

class _ForkNotificationSettingsScreenState
    extends State<ForkNotificationSettingsScreen>
    with WidgetsBindingObserver {
  int? _minutes;
  Set<ForkNotifChannel> _on = const {};
  Set<ForkNotifChannel> _blocked = const {};
  bool _allowed = true;
  DateTime? _checked;
  bool _podcasts = false;
  bool _chosen = false;
  bool _requestsHidden = false;

  /// The switches' changes, one after the other: each reads BookOrbit's
  /// settings, then writes them.
  Future<void> _turning = Future.value();
  int _pending = 0;

  ApiService? get _api => context.read<AuthProvider>().apiService;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
    unawaited(_follow());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from Android's settings, or from BookOrbit's, where any of it may
  // have changed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_load());
    unawaited(_follow());
  }

  Future<void> _load() async {
    // The check writes from an isolate of its own.
    await (await SharedPreferences.getInstance()).reload();
    final (minutes, on, blocked, allowed, checked, podcasts, chosen) = await (
      PlayerSettings.getEpisodeNotifIntervalMinutes(),
      forkEnabledNotifications(),
      forkBlockedNotificationChannels(),
      forkNotificationsAllowed(),
      forkNotificationsChecked(),
      ScopedPrefs.getStringList('subscribed_podcasts'),
      forkNotifIntervalChosen(),
    ).wait;
    if (!mounted) return;
    setState(() {
      _minutes = minutes;
      if (_pending == 0) _on = on;
      _blocked = blocked;
      _allowed = allowed;
      _checked = checked;
      _podcasts = podcasts.isNotEmpty;
      _chosen = chosen;
    });
  }

  /// Takes over what was changed in BookOrbit. Offline the phone's own stay.
  Future<void> _follow() async {
    final api = _api;
    if (api is! BookOrbitApiService) return;
    final server = await api.forkNotificationLevels(fresh: true);
    // A switch tapped meanwhile reads the settings itself.
    if (server == null || !mounted || _pending > 0 || api != _api) return;
    final on = await forkFollowBookOrbit(
      server.levels,
      requestsHidden: server.requestsHidden,
    );
    if (!mounted) return;
    setState(() {
      _requestsHidden = server.requestsHidden;
      if (_pending == 0) _on = on;
    });
  }

  Future<void> _setMinutes(int minutes) async {
    final api = _api;
    setState(() => _minutes = minutes);
    await PlayerSettings.setEpisodeNotifIntervalMinutes(minutes);
    await EpisodeNotificationService.syncRegistration();
    if (minutes > 0) await Permission.notification.request();
    await forkNoteNotificationStart(api);
    await _load();
  }

  void _turn(ForkNotifChannel type, bool on) {
    ForkHaptics.toggle(on);
    final api = _api;
    setState(() {
      _pending++;
      _on = on ? {..._on, type} : ({..._on}..remove(type));
    });
    _turning = _turning.then((_) async {
      var saved = false;
      try {
        saved = await forkTurnNotification(api, type, on);
      } catch (e) {
        debugPrint('[ForkNotif] switch not saved: $e');
      }
      _pending--;
      if (!mounted) return;
      if (!saved) {
        showOverlayToast(
          context,
          "Couldn't reach BookOrbit, so nothing was changed",
          icon: Icons.error_outline_rounded,
        );
      }
      await _load();
    });
  }

  Future<void> _allow() async {
    final status = await Permission.notification.request();
    if (!status.isGranted) await openAppSettings();
    await _load();
  }

  String _status(BuildContext context, bool checking) {
    if (!checking) return 'Nothing is checked while Lectern is closed';
    final checked = _checked;
    final now = DateTime.now();
    return [
      if (checked == null)
        'Not checked yet'
      else if (DateUtils.isSameDay(checked, now))
        'Last checked at ${TimeOfDay.fromDateTime(checked).format(context)}'
      else
        'Last checked on ${MaterialLocalizations.of(context).formatShortDate(checked)}',
      // Doze can hold a check back overnight, so only a whole day says it.
      if (checked != null && now.difference(checked) > const Duration(days: 1))
        "Android may be stopping it: allow Lectern unrestricted battery use",
      if (_podcasts)
        _chosen ? 'Podcasts use this too' : 'Pick a time to add podcasts',
    ].join('. ');
  }

  @override
  Widget build(BuildContext context) {
    final minutes = _minutes;
    final checking = minutes != null && minutes > 0;
    final theme = Theme.of(context);
    return SettingsPage(
      title: forkNotificationsTitle,
      child: minutes == null
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsGroup(
                  children: [
                    if (checking && !_allowed)
                      SettingsTile(
                        icon: Icons.notifications_off_outlined,
                        title: "Lectern can't show notifications",
                        subtitle: 'Tap to allow them on this phone',
                        onTap: _allow,
                      ),
                    ForkChoiceTile<int>(
                      title: 'Check every',
                      subtitle: _status(context, checking),
                      value: _intervals.contains(minutes)
                          ? minutes
                          : kForkNotifDefaultMinutes,
                      choices: _intervals,
                      label: _intervalLabel,
                      onChanged: _setMinutes,
                    ),
                  ],
                ),
                SettingsGroup(
                  label: 'Notify me about',
                  children: [
                    for (final type in ForkNotifChannel.values)
                      if (type.hiddenWith(requestsHidden: _requestsHidden))
                        SettingsSwitchTile(
                          title: type.title,
                          subtitle:
                              'Book requests are hidden in your BookOrbit '
                              'settings',
                          value: false,
                          onChanged: null,
                        )
                      else
                        SettingsSwitchTile(
                          title: type.title,
                          subtitle:
                              _on.contains(type) && _blocked.contains(type)
                              ? "Switched off in Android's settings for Lectern"
                              : type.description,
                          value: _on.contains(type),
                          onChanged: checking ? (v) => _turn(type, v) : null,
                        ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 28, 8),
                  child: Text(
                    'Switching one also changes it in BookOrbit, for the web '
                    'and your other devices.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
