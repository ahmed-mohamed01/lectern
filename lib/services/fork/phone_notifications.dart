// Fork-owned: BookOrbit's notifications on the phone (Android's shade), on
// top of upstream's background check (episode_notification_service.dart): the
// account's switches, kept alike with BookOrbit's own settings, their Android
// channels, and taking down what is over. The decisions are in
// notification_rules.dart, the check itself in phone_notification_check.dart
// and the tap in widgets/fork/notification_tap.dart. See FORK_NOTES.md.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/app_platform.dart';
import '../api_service.dart';
import '../bookorbit_notification_socket.dart';
import '../player_settings.dart';
import '../scoped_prefs.dart';
import '../server_notifications.dart';
import '../user_account_service.dart';
import 'notification_covers.dart';
import 'notification_rules.dart';

export 'notification_covers.dart';
export 'notification_rules.dart';

/// Where upstream's check keeps the time it has told about, per account.
const kForkNotifiedThroughKey = 'bookorbit_notified_through';

const _levelsKey = 'fork_notify_levels';
const _seenKey = 'fork_notify_seen';
const _checkedKey = 'fork_notify_checked';
// For the phone, not an account: whose notifications are up, and the channels
// Android has.
const _shadeScopeKey = 'fork_notify_shade_scope';
const _channelsKey = 'fork_notify_channels';

const kForkNotificationGroup = 'com.ahmed.lectern.BOOKORBIT';
const _channelGroup = 'bookorbit';

AndroidFlutterLocalNotificationsPlugin? get _android => AppPlatform.isAndroid
    ? FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
    : null;

// ── The account ──

bool _signedIn = false;
StreamSubscription<ServerNotification>? _live;

/// Called with every account change; signing out takes the account's
/// notifications down. Also starts noting the ones the open app shows as they
/// come, for as long as the app runs.
void forkNotificationsSignedIn(bool signedIn) {
  if (!AppPlatform.isAndroid) return;
  _live ??= BookOrbitNotificationSocket.instance.incoming.listen(
    (n) => unawaited(forkNotificationSeen(n)),
  );
  if (_signedIn && !signedIn) unawaited(forkClearShade());
  _signedIn = signedIn;
}

/// Readies the checks for [api]'s account: the last account's notifications
/// go, and one never checked starts at what BookOrbit lists now. Android first
/// runs the check some 10 to 15 minutes after it is scheduled, and that run
/// would only note the time, so anything that came meanwhile was lost. With
/// the check off the time goes, so turning it back on starts over rather than
/// bringing up everything missed.
Future<void> forkNoteNotificationStart(ApiService? api, {DateTime? now}) async {
  final prefs = await SharedPreferences.getInstance();
  // The check writes from an isolate of its own.
  await prefs.reload();
  final scope = UserAccountService().activeScopeKey;
  final shade = prefs.getString(_shadeScopeKey);
  if (shade != null && shade != scope) await forkClearShade();
  if (api == null || !api.isBookOrbit) return;
  if (await PlayerSettings.getEpisodeNotifIntervalMinutes() <= 0) {
    await ScopedPrefs.remove(kForkNotifiedThroughKey);
    return;
  }
  await forkSyncNotificationChannels();
  if (await ScopedPrefs.getInt(kForkNotifiedThroughKey) != null) return;
  final page = await api.serverNotifications(limit: 1);
  if (scope != UserAccountService().activeScopeKey) return;
  await ScopedPrefs.setInt(
    kForkNotifiedThroughKey,
    forkNotifStart(page?.items, now ?? DateTime.now()),
  );
}

// ── The switches ──

Future<Set<ForkNotifChannel>> forkEnabledNotifications() async => {
  for (final c in ForkNotifChannel.values)
    if (await ScopedPrefs.getBool(c.prefsKey) ?? c.onByDefault) c,
};

Future<void> _save(Set<ForkNotifChannel> on, ForkNotifLevels levels) async {
  final was = await forkEnabledNotifications();
  for (final c in ForkNotifChannel.values) {
    if (was.contains(c) != on.contains(c)) {
      await ScopedPrefs.setBool(c.prefsKey, on.contains(c));
    }
  }
  await ScopedPrefs.setString(_levelsKey, jsonEncode(levels));
  await forkSyncNotificationChannels();
}

Future<ForkNotifLevels?> _lastLevels() async {
  try {
    final raw = jsonDecode(await ScopedPrefs.getString(_levelsKey) ?? '');
    return {for (final e in (raw as Map).entries) '${e.key}': '${e.value}'};
  } catch (_) {
    return null;
  }
}

/// Takes over what changed in BookOrbit's settings, read as [stored] with
/// book requests perhaps hidden ([requestsHidden]), since the last time, and
/// gives the types on now.
Future<Set<ForkNotifChannel>> forkFollowBookOrbit(
  ForkNotifLevels stored, {
  bool requestsHidden = false,
}) async {
  final levels = forkSentLevels(stored, requestsHidden: requestsHidden);
  final on = await forkEnabledNotifications();
  final before = await _lastLevels();
  // Even with nothing new there: a restored backup may have put back on a type
  // BookOrbit has off.
  final next = forkFollowLevels(on: on, levels: levels, before: before);
  if (!mapEquals(before, levels) || !setEquals(next, on)) {
    await _save(next, levels);
  }
  return next;
}

/// Turns [type] on or off here and in BookOrbit. False when BookOrbit
/// couldn't be changed; then nothing is.
Future<bool> forkTurnNotification(
  ApiService? api,
  ForkNotifChannel type,
  bool turnOn,
) async {
  if (api is! BookOrbitApiService) return false;
  final scope = UserAccountService().activeScopeKey;
  final server = await api.forkNotificationLevels(fresh: true);
  if (server == null ||
      scope != UserAccountService().activeScopeKey ||
      (turnOn && type.hiddenWith(requestsHidden: server.requestsHidden))) {
    return false;
  }
  final hidden = server.requestsHidden;
  final on = await forkFollowBookOrbit(server.levels, requestsHidden: hidden);
  turnOn ? on.add(type) : on.remove(type);
  // From the levels as stored, so a hidden category's isn't taken for off;
  // and none for it while hidden, as BookOrbit sends nothing of it anyway.
  final changes = forkLevelChanges(
    type,
    turnOn: turnOn,
    on: on,
    levels: server.levels,
    approves: server.approves,
  );
  if (hidden) changes.remove(kForkRequestsCategory);
  if (changes.isNotEmpty && !await api.setNotificationLevels(changes)) {
    return false;
  }
  if (scope != UserAccountService().activeScopeKey) return true;
  await _save(
    on,
    forkSentLevels({...server.levels, ...changes}, requestsHidden: hidden),
  );
  return true;
}

// ── Android's channels ──

/// Makes a channel for each type that is on, so Android's settings list the
/// same ones as Lectern's, and drops the others. Making one again keeps, or
/// brings back, what the user chose for it there. Does nothing when Android
/// has them already.
Future<void> forkSyncNotificationChannels() async {
  final android = _android;
  if (android == null) return;
  final on = await forkEnabledNotifications();
  final prefs = await SharedPreferences.getInstance();
  final want = [
    for (final c in ForkNotifChannel.values)
      if (on.contains(c)) '${c.id}:${c.title}:${c.description}',
  ].join('|');
  if (prefs.getString(_channelsKey) == want) return;
  await android.createNotificationChannelGroup(
    const AndroidNotificationChannelGroup(_channelGroup, 'BookOrbit'),
  );
  for (final c in ForkNotifChannel.values) {
    if (on.contains(c)) {
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          c.id,
          c.title,
          description: c.description,
          groupId: _channelGroup,
        ),
      );
    } else {
      await android.deleteNotificationChannel(c.id);
    }
  }
  // Upstream's one channel for all of them.
  await android.deleteNotificationChannel('bookorbit_notifications');
  await prefs.setString(_channelsKey, want);
}

/// The types switched off in Android's own settings.
Future<Set<ForkNotifChannel>> forkBlockedNotificationChannels() async {
  final blocked = {
    for (final c
        in await _android?.getNotificationChannels() ??
            const <AndroidNotificationChannel>[])
      if (c.importance == Importance.none) c.id,
  };
  return {
    for (final c in ForkNotifChannel.values)
      if (blocked.contains(c.id)) c,
  };
}

/// Whether Android lets the app show notifications at all.
Future<bool> forkNotificationsAllowed() async =>
    await _android?.areNotificationsEnabled() ?? true;

// ── What the app has shown ──

/// Notes that the open app showed [n] as it came, so the check doesn't tell
/// about it again. Kept apart from the check's own time, which would pass
/// others the app never showed.
Future<void> forkNotificationSeen(ServerNotification n) =>
    // One after the other: two can come at once, and each adds to the list.
    _seeing = _seeing.then((_) => _noteSeen(n)).catchError((Object e) {
      debugPrint('[ForkNotif] shown notification not noted: $e');
    });

Future<void> _seeing = Future.value();

Future<void> _noteSeen(ServerNotification n) async {
  final seen = await ScopedPrefs.getStringList(_seenKey);
  final next = [...seen, forkNotifArrival(n)];
  await ScopedPrefs.setStringList(
    _seenKey,
    next.length > 50 ? next.sublist(next.length - 50) : next,
  );
}

Future<Set<String>> forkSeenNotifications() async =>
    (await ScopedPrefs.getStringList(_seenKey)).toSet();

/// When the check last read BookOrbit's list.
Future<DateTime?> forkNotificationsChecked() async {
  final at = await ScopedPrefs.getInt(_checkedKey);
  return at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
}

Future<void> forkNoteNotificationsChecked() =>
    ScopedPrefs.setInt(_checkedKey, DateTime.now().millisecondsSinceEpoch);

// ── In the shade ──

/// Notes whose notifications are up, for [forkNoteNotificationStart].
Future<void> forkNoteShadeScope() async =>
    (await SharedPreferences.getInstance()).setString(
      _shadeScopeKey,
      UserAccountService().activeScopeKey,
    );

Future<Set<int>> _showing() async => {
  for (final a
      in await _android?.getActiveNotifications() ??
          const <ActiveNotification>[])
    if (a.groupKey == kForkNotificationGroup) ?a.id,
};

/// Takes down the notifications [over] picks of those up, and the header when
/// it would be left alone: Android keeps one the app posted itself.
Future<void> _takeDown(Set<int> Function(Set<int> showing) over) async {
  try {
    final showing = await _showing();
    if (showing.isEmpty) return;
    final gone = over(showing);
    final left = showing.difference({...gone, kForkNotifHeaderId});
    if (left.isEmpty && showing.contains(kForkNotifHeaderId)) {
      gone.add(kForkNotifHeaderId);
    }
    for (final id in gone) {
      await _android?.cancel(id);
    }
  } catch (e) {
    debugPrint('[ForkNotif] shade not tidied: $e');
  }
}

/// Takes down every BookOrbit notification, or only the one for [only].
Future<void> forkClearShade({int? only}) => _takeDown(
  (showing) => only == null
      ? {...showing}
      : showing.intersection({forkPhoneNotificationId(only)}),
);

/// Takes down those read or cleared elsewhere, going by [items] of BookOrbit's
/// [total]. One with a request on its way stays to say how it went.
Future<void> forkTidyShade(List<ServerNotification> items, int total) async {
  final requesting = await _requesting();
  await _takeDown((showing) {
    final single = showing.difference({kForkNotifHeaderId, kForkNotifMoreId});
    final stale = forkStaleNotifications(single, items, total)
      ..removeAll(requesting);
    final unread = items.where((n) => !n.read).length;
    return {
      ...stale,
      if (showing.contains(kForkNotifMoreId) &&
          items.length >= total &&
          unread <= single.length - stale.length)
        kForkNotifMoreId,
    };
  });
}

// ── Requests from a notification ──
//
// Kept apart from the notification itself: the button, and each format's
// request, run in isolates of their own, and the two can be on their way at
// once. A key per format, so neither can overwrite the other's. Not through
// ScopedPrefs, as the button's isolate has no account loaded.

const _requestPrefix = 'fork_notify_request|';

/// After this a request that never said how it went no longer hides its button.
const _requestExpiry = Duration(days: 1);

String _requestKey(String scope, int id, String format) =>
    '$_requestPrefix$id|$format|$scope';

/// Zero is taken by BookOrbit; else when it was asked for.
ForkRequestState? _requestState(int? value) => switch (value) {
  null => null,
  0 => ForkRequestState.done,
  final at
      when DateTime.now().millisecondsSinceEpoch - at <
          _requestExpiry.inMilliseconds =>
    ForkRequestState.pending,
  _ => null,
};

/// The requests made from the notification for [id] of account [scope].
Future<Map<String, ForkRequestState>> forkRequestsFor(
  String scope,
  int id,
) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return {
    for (final f in const ['ebook', 'audiobook'])
      f: ?_requestState(prefs.getInt(_requestKey(scope, id, f))),
  };
}

/// Saves where a request stands; null forgets it, so its button comes back.
Future<void> forkSetRequest(
  String scope,
  int id,
  String format,
  ForkRequestState? state,
) async {
  final prefs = await SharedPreferences.getInstance();
  final key = _requestKey(scope, id, format);
  switch (state) {
    case null:
      await prefs.remove(key);
    case ForkRequestState.done:
      await prefs.setInt(key, 0);
    case ForkRequestState.pending:
      await prefs.setInt(key, DateTime.now().millisecondsSinceEpoch);
  }
}

Iterable<(String, int)> _requests(SharedPreferences prefs) sync* {
  for (final key in prefs.getKeys()) {
    if (!key.startsWith(_requestPrefix)) continue;
    final id = int.tryParse(key.split('|')[1]);
    if (id != null) yield (key, forkPhoneNotificationId(id));
  }
}

Future<Set<int>> _requesting() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return {
    for (final (key, id) in _requests(prefs))
      if (_requestState(prefs.getInt(key)) == ForkRequestState.pending) id,
  };
}

/// Forgets the requests, and the covers, whose notifications are gone.
Future<void> forkForgetGone() async {
  final prefs = await SharedPreferences.getInstance();
  final showing = await _showing();
  await forkDropNotificationCovers(showing);
  for (final (key, id) in _requests(prefs).toList()) {
    if (_requestState(prefs.getInt(key)) != ForkRequestState.pending &&
        !showing.contains(id)) {
      await prefs.remove(key);
    }
  }
}
