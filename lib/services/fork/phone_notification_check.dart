part of '../episode_notification_service.dart';

// Fork: the background check's BookOrbit half, in place of upstream's
// `_checkServerNotifications`: a channel per type, buttons that request a
// new release, and a group header of its own. The same last-checked time, so
// either can follow the other. What to show is decided in
// notification_rules.dart. See FORK_NOTES.md.

const _forkRequestTask = 'com.ahmed.lectern.requestRelease';

/// The reason given when the fault is the app's.
const _forkNotSent = 'Something went wrong';

/// How long a request keeps trying a server it can't reach.
const _forkRequestPatience = Duration(hours: 1);

/// Checks BookOrbit's list, then says whether the podcasts are to be checked
/// too: not until the account picked an interval itself.
Future<bool> _forkCheckServerNotifications(
  ApiService api,
  FlutterLocalNotificationsPlugin plugin,
) async {
  try {
    await _forkCheckBookOrbit(api, plugin);
  } catch (e) {
    debugPrint('[EpisodeNotif] BookOrbit notifications check failed: $e');
  }
  return forkNotifIntervalChosen();
}

Future<void> _forkCheckBookOrbit(
  ApiService api,
  FlutterLocalNotificationsPlugin plugin,
) async {
  if (!await forkNotificationsAllowed()) {
    // Starts over once allowed, rather than with everything missed.
    await ScopedPrefs.remove(kForkNotifiedThroughKey);
    debugPrint('[EpisodeNotif] BookOrbit notifications: not allowed');
    return;
  }
  if (!await api.hasServerNotifications()) {
    debugPrint('[EpisodeNotif] BookOrbit notifications: none for this account');
    return;
  }
  // The account read above holds the settings too, so this asks nothing more.
  final server = api is BookOrbitApiService
      ? await api.forkNotificationLevels()
      : null;
  final enabled = server == null
      ? await forkEnabledNotifications()
      : await forkFollowBookOrbit(
          server.levels,
          requestsHidden: server.requestsHidden,
        );
  if (enabled.isEmpty) {
    await ScopedPrefs.remove(kForkNotifiedThroughKey);
    debugPrint('[EpisodeNotif] BookOrbit notifications: every type is off');
    return;
  }
  final page = await api.serverNotifications(limit: 100);
  if (page == null) {
    debugPrint('[EpisodeNotif] BookOrbit notifications: list not read');
    return;
  }
  await forkNoteNotificationsChecked();
  await forkTidyShade(page.items, page.total);
  await forkForgetGone();
  final through = await ScopedPrefs.getInt(kForkNotifiedThroughKey);
  if (through == null) {
    await ScopedPrefs.setInt(
      kForkNotifiedThroughKey,
      forkNotifStart(page.items, DateTime.now()),
    );
    debugPrint(
      '[EpisodeNotif] BookOrbit notifications: first check, noting the time',
    );
    return;
  }
  // A type switched off, here or in Android's settings, neither takes one of
  // the five places nor counts in "more".
  final plan = forkPlanNotifications(
    page.items,
    through: through,
    on: enabled.difference(await forkBlockedNotificationChannels()),
    seen: await forkSeenNotifications(),
  );
  if (plan.shown.isNotEmpty) {
    await forkSyncNotificationChannels();
    await forkNoteShadeScope();
    final scope = UserAccountService().activeScopeKey;
    final wanted = forkWantedFormats(
      await PlayerSettings.getWatchlistRequestFormat(),
    );
    await forkSaveNotificationCovers(api, plan.shown);
    for (final n in plan.shown) {
      final body = n.message ?? '';
      await _forkShow(
        plugin,
        (notification: n, scope: scope, wanted: wanted),
        [n.count > 1 ? '$body (${n.count}x)'.trim() : body],
      );
    }
    final channel = ForkNotifChannel.of(plan.shown.last);
    if (plan.folded > 0) {
      await plugin.show(
        kForkNotifMoreId,
        'More notifications',
        // No number: later checks fold more into this same line.
        'Open Lectern to see them all',
        _forkDetails(channel),
        payload: 'bonotif',
      );
    }
    // Left to itself Android stacks them under a header of its own, and a
    // tap on that only starts the app and clears them all; this one opens
    // the notifications sheet, and makes no sound.
    if (Platform.isAndroid) {
      await plugin.show(
        kForkNotifHeaderId,
        'BookOrbit',
        'New notifications',
        _forkDetails(channel, header: true),
        payload: 'bonotif',
      );
    }
  }
  await ScopedPrefs.setInt(kForkNotifiedThroughKey, plan.through);
  debugPrint(
    '[EpisodeNotif] BookOrbit notifications: ${plan.fresh} new, shown ${plan.shown.length}, '
    'folded ${plan.folded}',
  );
}

NotificationDetails _forkDetails(
  ForkNotifChannel channel, {
  bool header = false,
  bool update = false,
  String text = '',
  String? cover,
  List<({String id, String label})> actions = const [],
}) => NotificationDetails(
  android: AndroidNotificationDetails(
    channel.id,
    channel.title,
    channelDescription: channel.description,
    icon: 'drawable/ic_notification',
    groupKey: kForkNotificationGroup,
    setAsGroupSummary: header,
    groupAlertBehavior: header
        ? GroupAlertBehavior.children
        : GroupAlertBehavior.all,
    onlyAlertOnce: update,
    largeIcon: cover == null ? null : FilePathAndroidBitmap(cover),
    // No colour of its own for a problem (the cover's mark says it): Android
    // stops putting the pictures of a group on the left once one child's
    // icon differs from the rest.
    styleInformation: text.isEmpty ? null : BigTextStyleInformation(text),
    actions: [
      for (final a in actions)
        AndroidNotificationAction(a.id, a.label, cancelNotification: false),
    ],
  ),
  iOS: const DarwinNotificationDetails(
    threadIdentifier: 'bookorbit_notifications',
  ),
);

/// Shows a notification. With [requests] it is shown again, in silence, for a
/// request made from it: [lines] then say how that stands, in place of its own
/// words. Folded, Android shows them as one.
Future<void> _forkShow(
  FlutterLocalNotificationsPlugin plugin,
  ForkTappedNotification shown,
  List<String> lines, {
  Map<String, ForkRequestState>? requests,
}) async {
  final n = shown.notification;
  final id = forkPhoneNotificationId(n.id);
  await plugin.show(
    id,
    n.title.isEmpty ? 'BookOrbit' : n.title,
    lines.join(' · '),
    _forkDetails(
      ForkNotifChannel.of(n),
      update: requests != null,
      text: lines.join('\n'),
      cover: await forkNotificationCover(id),
      actions: forkRequestActions(
        n,
        wanted: shown.wanted,
        requests: requests ?? const {},
      ),
    ),
    payload: forkNotificationPayload(shown),
  );
}

/// Shows a notification again with how its requests stand.
Future<void> _forkShowRequests(
  ForkTappedNotification shown, {
  Map<String, String> failed = const {},
}) async {
  final requests = await forkRequestsFor(shown.scope, shown.notification.id);
  await _forkShow(
    FlutterLocalNotificationsPlugin(),
    shown,
    forkRequestStatus(requests, failed: failed),
    requests: requests,
  );
}

/// A button on a notification, in an isolate of its own with the app perhaps
/// closed. The request goes to WorkManager, which outlives this isolate and
/// waits for a connection.
@pragma('vm:entry-point')
void forkNotificationAction(NotificationResponse response) =>
    unawaited(_forkQueueRequest(response));

Future<void> _forkQueueRequest(NotificationResponse response) async {
  final formats = forkRequestedFormats(response.actionId);
  final tapped = forkParseNotificationPayload(response.payload);
  if (formats.isEmpty || tapped == null) return;
  final (notification: n, :scope, wanted: _) = tapped;
  try {
    // Said first, so it can't cover what the request then says.
    for (final f in formats) {
      await forkSetRequest(scope, n.id, f, ForkRequestState.pending);
    }
    await _forkShowRequests(tapped);
    await Workmanager().initialize(episodeNotifDispatcher);
    await Workmanager().registerOneOffTask(
      '$_forkRequestTask.${n.id}.${formats.join('+')}.$scope',
      _forkRequestTask,
      inputData: {
        'payload': response.payload!,
        'action': response.actionId!,
        'at': DateTime.now().millisecondsSinceEpoch,
      },
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.keep,
    );
  } catch (e) {
    debugPrint(
      '[EpisodeNotif] request from a notification failed to start: $e',
    );
    for (final f in formats) {
      await forkSetRequest(scope, n.id, f, null);
    }
    await _forkShowRequests(
      tapped,
      failed: {for (final f in formats) f: _forkNotSent},
    );
  }
}

/// Sends what [_forkQueueRequest] queued, one format after the other, and says
/// how it went on the notification. False asks WorkManager to try again, for
/// the formats still pending.
Future<bool> _forkRunRequest(Map<String, dynamic>? input) async {
  final asked = forkRequestedFormats(input?['action'] as String?);
  final tapped = forkParseNotificationPayload(input?['payload'] as String?);
  final workId = tapped == null ? null : forkReleaseWorkId(tapped.notification);
  if (tapped == null || asked.isEmpty || workId == null) return true;
  final (notification: n, :scope, wanted: _) = tapped;
  final before = await forkRequestsFor(scope, n.id);
  final formats = [
    for (final f in asked)
      if (before[f] == ForkRequestState.pending) f,
  ];

  Future<void> drop(Iterable<String> formats) async {
    for (final f in formats) {
      await forkSetRequest(scope, n.id, f, null);
    }
  }

  try {
    await EpisodeNotificationService.prepareBackgroundPreferences();
    // Signed out or on another account since: its notifications went with it.
    if (scope != UserAccountService().activeScopeKey) {
      await drop(formats);
      return true;
    }
    final api = await _buildApiService();
    if (api is! BookOrbitApiService) {
      await drop(formats);
      await _forkShowRequests(
        tapped,
        failed: {for (final f in formats) f: 'Sign in to Lectern first'},
      );
      return true;
    }
    final since =
        DateTime.now().millisecondsSinceEpoch -
        ((input?['at'] as num?)?.toInt() ?? 0);
    final failed = <String, String>{};
    var again = false;
    for (final f in formats) {
      final error = await api.watchlistRequest(workId, f);
      if (error == null) {
        await forkSetRequest(scope, n.id, f, ForkRequestState.done);
      } else if (error == forkWatchlistUnreachable &&
          since < _forkRequestPatience.inMilliseconds) {
        again = true;
      } else {
        failed[f] = error;
        await drop([f]);
      }
    }
    await _forkShowRequests(tapped, failed: failed);
    if (again) return false;
    // Read, it leaves the shade at the next check, so not while a format that
    // failed has its button there.
    final now = await forkRequestsFor(scope, n.id);
    if (asked.every((f) => now[f] == ForkRequestState.done)) {
      await api.markNotificationRead(n.id);
    }
  } catch (e) {
    debugPrint('[EpisodeNotif] request from a notification failed: $e');
    final now = await forkRequestsFor(scope, n.id);
    final left = [
      for (final f in formats)
        if (now[f] == ForkRequestState.pending) f,
    ];
    await drop(left);
    await _forkShowRequests(
      tapped,
      failed: {for (final f in left) f: _forkNotSent},
    );
  }
  return true;
}
