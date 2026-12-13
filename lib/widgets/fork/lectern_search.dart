// Fork-owned: the Lectern page's rows in Settings search, and opening a
// result on that page. Settings search lists only upstream's sections, so
// without this no fork setting can be found. See FORK_NOTES.md.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../screens/settings_search_index.dart';
import '../../services/fork/fork_settings.dart';
import '../../services/fork/haptics.dart';
import '../../utils/app_platform.dart';
import 'fork_settings_screen.dart';
import 'notification_settings_screen.dart' show forkNotificationsTitle;

/// The Lectern rows (title, words it also answers to), gated as
/// [ForkSettingsScreen] shows them: a hidden row would open the page with
/// nothing to point at.
List<(String, List<String>)> forkLecternSearchRows({
  required bool bookOrbit,
  required bool phone,
  required bool android,
  required bool web,
  required bool nightOnly,
  required bool haptics,
}) => [
  ("Show each book's own cover shape", const ['portrait', 'square']),
  ('Display single-book series as individual books', const ['one-book series']),
  if (bookOrbit && phone)
    ('Cache Library for offline viewing', const ['offline', 'download']),
  ('Ask if still listening', const ['away', 'sleep timer', 'pause']),
  ("Don't finish books while away", const ['away', 'sleep timer']),
  ('Away after', const ['away', 'minutes']),
  ('Only at night', const ['away', 'night']),
  if (nightOnly) ('Night hours', const ['away', 'night']),
  ('Vibration feedback', const ['haptics', 'vibrate']),
  if (haptics) ...[
    ('Vibrate on taps', const ['haptics']),
    ('Tick while scrolling', const ['haptics', 'home shelf']),
    ('Bump at the end of a list', const ['haptics']),
  ],
  if (bookOrbit && android)
    (forkNotificationsTitle, const ['new releases', 'new books', 'alerts']),
  if (bookOrbit) ('Watchlist', const ['requests', 'new releases']),
  if (!web) ('Text to speech', const ['read ebooks aloud', 'tts']),
];

SettingSearchEntry forkLecternEntry(String title, List<String> extras) =>
    SettingSearchEntry(forkLecternTitle, forkLecternTitle, title, extras);

/// Settings search's Lectern entries, for the state the page is in now.
List<SettingSearchEntry> forkLecternSearchEntries(BuildContext context) => [
  for (final (title, extras) in forkLecternSearchRows(
    bookOrbit: context.read<AuthProvider>().isBookOrbit,
    phone: !AppPlatform.lacksPhonePlugins,
    android: AppPlatform.isAndroid && !AppPlatform.isTv,
    web: AppPlatform.isWeb,
    nightOnly: ForkSettings.unattendedNightOnly,
    haptics: ForkHaptics.enabled,
  ))
    forkLecternEntry(title, extras),
];

/// Opens Lectern, pulsing [highlight] once the page is in, as upstream's
/// sections do for a search result.
void forkOpenLectern(BuildContext context, {String? highlight}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ForkSettingsScreen(highlight: highlight),
    ),
  );
}
