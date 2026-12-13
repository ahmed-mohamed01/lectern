// Fork-owned: how often the background check runs while the account has no
// choice of its own (PlayerSettings.getEpisodeNotifIntervalMinutes). On its
// own so PlayerSettings doesn't pull in the notifications. See FORK_NOTES.md.
import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/app_platform.dart';
import '../scoped_prefs.dart';
import '../server_backend.dart';

/// Android's shortest interval for background work.
const kForkNotifDefaultMinutes = 15;

/// Every 15 minutes for BookOrbit on an Android phone, else off as upstream.
/// A stored choice, Off included, always wins.
Future<int> forkNotifDefaultMinutes() async {
  if (!AppPlatform.isAndroid || AppPlatform.isTv) return 0;
  final prefs = await SharedPreferences.getInstance();
  return forkNotifDefaultFor(
    ServerBackend.fromKey(prefs.getString(ServerBackend.prefsKey)),
  );
}

int forkNotifDefaultFor(ServerBackend backend) =>
    backend.isBookOrbit ? kForkNotifDefaultMinutes : 0;

/// Whether the account picked an interval. Until then the check is BookOrbit's
/// only: podcast alerts and downloads stay off, as upstream has them.
Future<bool> forkNotifIntervalChosen() =>
    ScopedPrefs.containsKey('episodeNotifIntervalMinutes');

/// [minutes] for a backup, or null for the 15 that came by itself: restored it
/// would pass for a choice, and turn podcasts on. Off is kept, as upstream.
Future<int?> forkNotifIntervalToKeep(int minutes) async =>
    minutes <= 0 || await forkNotifIntervalChosen() ? minutes : null;
