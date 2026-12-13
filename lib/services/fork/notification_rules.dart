// Fork-owned: the decisions behind BookOrbit's notifications on the phone,
// with no plugin or storage calls: which type each belongs to, how the types
// map to BookOrbit's own settings, which to show, which to take down again,
// and what a shown one carries. See FORK_NOTES.md.
import 'dart:convert';

import '../server_notifications.dart';
import 'watchlist_view_prefs.dart';

/// The types of BookOrbit notification, each with a switch on Lectern >
/// Notifications and, while that is on, an Android channel, so its sound is
/// its own too. [categories] are the BookOrbit settings behind it.
enum ForkNotifChannel {
  releases('New releases', 'A book by an author you watch is out', [
    'monitored',
  ], on: true),
  ready('New books', 'A book you requested is in your library', [
    kForkRequestsCategory,
  ], on: true),
  attention(
    'Needs attention',
    'Something failed, or waits for your review or approval',
    [],
    on: true,
  ),
  requests('Book requests', 'One of yours was approved', [
    kForkRequestsCategory,
  ]),
  guides('Story guides', 'One is ready', ['storyGuides']),
  readAlongs('Read alongs', 'One is ready', ['readAloud']),
  achievements('Achievements', 'You unlocked one', ['achievements']),
  imports('Imports', 'Book Dock or a web serial added books', [
    'bookDock',
    'webSerials',
  ]),
  server('Server tasks', 'Finished scans, metadata, file changes and email', [
    'scanning',
    'metadata',
    'authorEnrichment',
    'email',
    'migration',
    'fileWriteBack',
    'fileRename',
    'bulkRename',
    'bulkActions',
  ]);

  const ForkNotifChannel(
    this.title,
    this.description,
    this.categories, {
    bool on = false,
  }) : onByDefault = on;

  final String title;
  final String description;
  final List<String> categories;
  final bool onByDefault;

  String get id => 'bookorbit_$name';

  /// Whether BookOrbit sends none of this type while the account hides book
  /// requests ([requestsHidden]), so its switch can't be turned on.
  bool hiddenWith({required bool requestsHidden}) =>
      requestsHidden && categories.contains(kForkRequestsCategory);

  /// Per account, like the notifications.
  String get prefsKey => 'fork_notify_$name';

  /// [attention] takes BookOrbit's warnings and errors, a request waiting for
  /// approval (sent only to those who approve), and any type this app doesn't
  /// know, which is better shown than lost.
  static ForkNotifChannel of(ServerNotification n) => switch (n.type) {
    'monitored_release_available' => releases,
    'book_request_available' => ready,
    'book_request_submitted' => attention,
    'web_serial_completed' => imports,
    _ when n.severity != NotificationSeverity.success => attention,
    _ => switch (n.category) {
      'bookRequests' => requests,
      'storyGuides' => guides,
      'readAloud' => readAlongs,
      'achievements' => achievements,
      'bookDock' => imports,
      null => attention,
      _ => server,
    },
  };
}

// ── BookOrbit's own settings ──

/// Book requests' category, which BookOrbit also silences while the account
/// hides book requests.
const kForkRequestsCategory = 'bookRequests';
//
// BookOrbit keeps a level per category: off, problems, or all. It creates
// nothing a level leaves out, so the switches and the levels are kept alike.

/// Every category BookOrbit has.
final List<String> forkNotifCategories = {
  for (final t in ForkNotifChannel.values) ...t.categories,
}.toList();

/// Whether [category]'s notifications are all good news, so it is off or all.
bool _noProblems(String category) => !notificationCategoryHasProblems(category);

typedef ForkNotifLevels = Map<String, String>;

/// [levels] as what BookOrbit sends: nothing of book requests while the
/// account hides them ([requestsHidden]), whatever their level.
ForkNotifLevels forkSentLevels(
  ForkNotifLevels levels, {
  required bool requestsHidden,
}) => requestsHidden
    ? {...levels, kForkRequestsCategory: notificationLevelOff}
    : levels;

String _level(ForkNotifLevels levels, String category) =>
    levels[category] ?? notificationLevelAll;

/// Whether BookOrbit's [levels] let anything of type [t] through.
bool forkLevelsAllow(ForkNotifLevels levels, ForkNotifChannel t) =>
    t == ForkNotifChannel.attention
    ? forkNotifCategories.any(
        (c) => !_noProblems(c) && _level(levels, c) != notificationLevelOff,
      )
    : t.categories.any((c) => _level(levels, c) == notificationLevelAll);

/// The types on after reading [levels] from BookOrbit, when [on] were on and
/// [before] is what it said last time (null the first time). A type BookOrbit
/// stopped sending goes off and one it started sending comes on; the rest keep
/// the phone's own choice.
Set<ForkNotifChannel> forkFollowLevels({
  required Set<ForkNotifChannel> on,
  required ForkNotifLevels levels,
  ForkNotifLevels? before,
}) => {
  for (final t in ForkNotifChannel.values)
    if (forkLevelsAllow(levels, t) &&
        (on.contains(t) || (before != null && !forkLevelsAllow(before, t))))
      t,
};

/// What to change in BookOrbit's [levels] for turning [type] on or off, which
/// leaves [on]. A category another type still needs stays as it is, and one
/// that only failures are wanted from goes to problems. [approves]: the
/// account approves requests, and those waiting come as good news, so problems
/// would leave them out.
ForkNotifLevels forkLevelChanges(
  ForkNotifChannel type, {
  required bool turnOn,
  required Set<ForkNotifChannel> on,
  required ForkNotifLevels levels,
  required bool approves,
}) {
  String problems(String c) => _noProblems(c)
      ? notificationLevelOff
      : c == 'bookRequests' && approves
      ? notificationLevelAll
      : notificationLevelProblems;
  const order = [
    notificationLevelOff,
    notificationLevelProblems,
    notificationLevelAll,
  ];
  bool needed(String c) => on.any((t) => t.categories.contains(c));
  String want(String c, String now) {
    if (type == ForkNotifChannel.attention) {
      if (turnOn) return problems(c);
      // All may be what another app wants; only this one's own level goes,
      // which for requests waiting for approval is all.
      return now == notificationLevelProblems ||
              (problems(c) == notificationLevelAll && !needed(c))
          ? notificationLevelOff
          : now;
    }
    if (turnOn || needed(c)) return notificationLevelAll;
    return on.contains(ForkNotifChannel.attention)
        ? problems(c)
        : notificationLevelOff;
  }

  final changes = <String, String>{};
  for (final c
      in type == ForkNotifChannel.attention
          ? forkNotifCategories
          : type.categories) {
    final now = _level(levels, c);
    final next = want(c, now);
    // Turning on never lowers a level, and turning off never raises one.
    final step = order.indexOf(next) - order.indexOf(now);
    if (turnOn ? step > 0 : step < 0) changes[c] = next;
  }
  return changes;
}

// ── What to show ──

int _at(ServerNotification n) => n.when?.millisecondsSinceEpoch ?? 0;

/// One arrival of [n]: one that happens again keeps its id and gets a new time.
String forkNotifArrival(ServerNotification n) => '${n.id}@${_at(n)}';

/// Where an account's checks start: at the newest one BookOrbit lists, by its
/// clock rather than the phone's, or [now] when the list couldn't be read.
int forkNotifStart(List<ServerNotification>? items, DateTime now) =>
    items == null
    ? now.millisecondsSinceEpoch
    : items.fold(0, (newest, n) => _at(n) > newest ? _at(n) : newest);

typedef ForkNotifPlan = ({
  List<ServerNotification> shown,
  int folded,
  int fresh,
  int through,
});

/// What a check that last reached [through] shows of [items]: the unread newer
/// ones of the types [on] that the open app has not shown already ([seen], see
/// [forkNotifArrival]). At most five on their own, as upstream; more fold into
/// one line. The new time passes the ones left out too.
ForkNotifPlan forkPlanNotifications(
  List<ServerNotification> items, {
  required int through,
  required Set<ForkNotifChannel> on,
  Set<String> seen = const {},
}) {
  final fresh = items.where((n) => !n.read && _at(n) > through).toList()
    ..sort((a, b) => _at(a).compareTo(_at(b)));
  final wanted = [
    for (final n in fresh)
      if (on.contains(ForkNotifChannel.of(n)) &&
          !seen.contains(forkNotifArrival(n)))
        n,
  ];
  final shown = wanted.length > 5 ? wanted.sublist(wanted.length - 4) : wanted;
  return (
    shown: shown,
    folded: wanted.length - shown.length,
    fresh: fresh.length,
    through: fresh.isEmpty ? through : _at(fresh.last),
  );
}

// ── In the shade ──

/// Android's ids for them: a range of their own, apart from upstream's.
const kForkNotifHeaderId = 0x43000000;
const kForkNotifMoreId = 0x43000001;
int forkPhoneNotificationId(int serverId) => 0x42000000 | (serverId & 0xFFFFFF);

/// Which of the phone notifications [showing] are over: read in [items], or
/// gone from them when the list is whole ([total]).
Set<int> forkStaleNotifications(
  Set<int> showing,
  List<ServerNotification> items,
  int total,
) {
  final read = <int>{}, unread = <int>{};
  for (final n in items) {
    (n.read ? read : unread).add(forkPhoneNotificationId(n.id));
  }
  final whole = items.length >= total;
  return {
    for (final id in showing)
      if (read.contains(id) || (whole && !unread.contains(id))) id,
  };
}

// ── Requesting a release ──

/// Whether a request for a format is on its way or was taken.
enum ForkRequestState { pending, done }

/// The formats a release notification says the book is out in, for one that
/// can be requested from the phone.
List<String> _releaseFormats(ServerNotification n) {
  final formats = n.meta['formats'];
  if (!forkIsReleaseNotification(n) ||
      forkReleaseWorkId(n) == null ||
      formats is! List)
    return const [];
  return [
    for (final f in _formats)
      if (formats.contains(f)) f,
  ];
}

/// The watched book a release notification is about.
String? forkReleaseWorkId(ServerNotification n) => switch (n.meta['workId']) {
  final String id when id.isNotEmpty => id,
  final num id => '$id',
  _ => null,
};

const _formats = ['ebook', 'audiobook'];
const _requestAction = 'request:';

/// The formats the account's Watchlist setting ("Request formats") covers.
List<String> forkWantedFormats(String setting) =>
    _formats.contains(setting) ? [setting] : _formats;

/// The button on a release notification: for the formats it is out in that the
/// account asks for ([wanted]), together, without those already in [requests].
/// It names them once there is more than one it could mean.
List<({String id, String label})> forkRequestActions(
  ServerNotification n, {
  List<String> wanted = _formats,
  Map<String, ForkRequestState> requests = const {},
}) {
  final out = _releaseFormats(n);
  final left = [
    for (final f in out)
      if (wanted.contains(f) && !requests.containsKey(f)) f,
  ];
  if (left.isEmpty) return const [];
  return [
    (
      id: '$_requestAction${left.join('+')}',
      label: left.length > 1
          ? 'Request both'
          : out.length > 1
          ? 'Request ${left.single}'
          : 'Request',
    ),
  ];
}

/// The formats a tapped button asks for; none when it isn't a request.
List<String> forkRequestedFormats(String? actionId) {
  if (actionId == null || !actionId.startsWith(_requestAction)) return const [];
  final asked = actionId.substring(_requestAction.length).split('+');
  return [
    for (final f in _formats)
      if (asked.contains(f)) f,
  ];
}

/// How the requests from a notification stand, a line for each state: those
/// taken, those on their way, and those in [failed] with the reason. Formats
/// in the same state share a line.
List<String> forkRequestStatus(
  Map<String, ForkRequestState> requests, {
  Map<String, String> failed = const {},
}) {
  String? line(bool Function(String format) when, String says) {
    final names = _formats.where(when).join(' and ');
    return names.isEmpty
        ? null
        : '${names[0].toUpperCase()}${names.substring(1)} $says';
  }

  return [
    ?line((f) => requests[f] == ForkRequestState.done, 'requested'),
    ?line((f) => requests[f] == ForkRequestState.pending, 'being requested…'),
    for (final reason in failed.values.toSet())
      ?line(
        (f) => failed[f] == reason,
        'not requested: ${reason.replaceFirst(RegExp(r'\.$'), '')}',
      ),
  ];
}

// ── Its cover ──

/// BookOrbit's path to the cover of the book [n] is about, or null when it
/// isn't about one. A release shows the cover the Watchlist would: [work]'s,
/// as BookOrbit's watched releases list it.
String? forkNotificationCoverPath(
  ServerNotification n, [
  Map<String, dynamic>? work,
]) {
  if (forkIsReleaseNotification(n)) {
    if (work == null) return null;
    final pick = WatchlistCoverSource.of(
      work,
      _releaseFormats(n),
    ).pick(WatchlistViewPrefs.cover);
    if (pick.ownedBookId case final id?) {
      return '/books/$id/thumbnail?medium=${pick.slot}';
    }
    final url = pick.url;
    return url == null
        ? null
        : '/monitored/cover?url=${Uri.encodeQueryComponent(url)}';
  }
  final link = forkNotificationLink(n);
  return link?.kind == NotificationLinkKind.book &&
          int.tryParse(link!.bookId!) != null
      ? '/books/${link.bookId}/thumbnail'
      : null;
}

/// The book request [n] is about, if it is about one.
int? forkNotificationRequestId(ServerNotification n) =>
    n.type.startsWith('book_request_') ? _int(n.meta['requestId']) : null;

/// BookOrbit's paths to a [request]'s cover, best first: the library book it
/// became, then the cover it was asked for with, through BookOrbit, which
/// fetches it from the few sites it trusts and refuses the rest.
List<String> forkRequestCoverPaths(Map<String, dynamic> request) {
  final book = _int(request['matchedBookId']);
  final url = request['coverUrl'];
  return [
    if (book != null)
      request['mediaKind'] == 'audiobook'
          ? '/books/$book/thumbnail?medium=audio'
          : '/books/$book/thumbnail',
    if (url is String && url.startsWith('https://') && url.length <= 2048)
      '/monitored/cover?url=${Uri.encodeQueryComponent(url)}',
  ];
}

int? _int(Object? v) => v is int
    ? v
    : v is String
    ? int.tryParse(v)
    : null;

// ── Tapping one ──

/// Where [n] goes in the app: its link, or the book in its details when it
/// has none (Book auto-finalized, Read-aloud ready, a file renamed).
NotificationLink? forkNotificationLink(ServerNotification n) {
  final bookId = n.meta['bookId'];
  return n.link ??
      (bookId is num || (bookId is String && bookId.isNotEmpty)
          ? NotificationLink(NotificationLinkKind.book, '$bookId')
          : null);
}

/// About files in the Book Dock, which the app shows as a library.
bool forkIsDockNotification(ServerNotification n) =>
    n.category == 'bookDock' &&
    Uri.tryParse(n.actionUrl ?? '')?.path == '/book-dock';

/// A watched author's new release: its link names a BookOrbit web page the
/// app doesn't have, so it goes to the Watchlist's Recent releases.
bool forkIsReleaseNotification(ServerNotification n) =>
    n.type == 'monitored_release_available';

const _prefix = 'bonotif:';

/// What a phone notification for [n] carries, for its tap and its buttons.
/// [scope] is the account it came to, so a tap after an account switch can't
/// open another server's book with the same id. [wanted] are the formats its
/// button asks for, which the button's isolate has no account to look up.
String forkNotificationPayload(ForkTappedNotification shown) {
  final (notification: n, :scope, :wanted) = shown;
  return '$_prefix${jsonEncode({
    'scope': scope,
    'wanted': wanted,
    'id': n.id,
    'type': n.type,
    'actionUrl': n.actionUrl,
    'title': n.title,
    'meta': {
      for (final k in const ['bookId', 'workId', 'formats']) k: ?n.meta[k],
    },
  })}';
}

typedef ForkTappedNotification = ({
  ServerNotification notification,
  String scope,
  List<String> wanted,
});

/// The notification and account in [payload], or null when it isn't one of
/// [forkNotificationPayload]'s.
ForkTappedNotification? forkParseNotificationPayload(String? payload) {
  if (payload == null || !payload.startsWith(_prefix)) return null;
  try {
    final raw = jsonDecode(payload.substring(_prefix.length));
    final wanted = (raw as Map)['wanted'];
    final n = ServerNotification.fromJson(raw);
    return n == null
        ? null
        : (
            notification: n,
            scope: '${raw['scope'] ?? ''}',
            wanted: wanted is List
                ? _formats.where(wanted.contains).toList()
                : _formats,
          );
  } catch (_) {
    return null;
  }
}
