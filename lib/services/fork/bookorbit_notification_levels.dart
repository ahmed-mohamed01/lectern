part of '../api_service.dart';

// Fork-owned: what the phone's notifications read from BookOrbit: covers, and
// the account's notification settings, for the switches on Lectern >
// Notifications. Upstream's `notificationLevels` leaves out the
// categories its own sheet doesn't list (new releases, web serials). A `part`
// of api_service.dart so it can use the service's account read. Written with
// upstream's `setNotificationLevels`. See FORK_NOTES.md.

extension ForkBookOrbitNotificationLevels on BookOrbitApiService {
  /// The level of every category, as stored, whether the account approves
  /// requests, and whether it hides book requests, which BookOrbit then sends
  /// none of, whatever their level. Null when BookOrbit couldn't be read.
  /// Without [fresh] an account read from the last seconds will do.
  Future<({Map<String, String> levels, bool approves, bool requestsHidden})?> forkNotificationLevels({bool fresh = false}) async {
    try {
      final settings = await _mySettings(fresh: fresh);
      final stored = settings['notificationPreferences'];
      final hidden = settings['showBookRequests'] == false;
      return (
        levels: {
          for (final c in forkNotifCategories)
            c: resolveNotificationLevel(stored is Map ? stored[c] : null),
        },
        approves: await _can('manage_book_requests'),
        requestsHidden: hidden,
      );
    } catch (e) {
      debugPrint('[BookOrbit] Notification settings not read: $e');
      return null;
    }
  }

  /// The latest watched releases that are out, by work id: a notification
  /// names its work, and BookOrbit has no way to read one alone.
  Future<Map<String, Map<String, dynamic>>> forkReleasedWorks() async {
    final res = await _boGet('/monitored/releases', {'timing': 'released', 'sort': 'date', 'order': 'desc', 'size': 100});
    return {
      for (final r in ((res as Map)['items'] as List? ?? const []).whereType<Map>())
        if (r['work'] case final Map work) '${r['workId']}': Map<String, dynamic>.from(work),
    };
  }

  /// The book request [id], as its own page shows it.
  Future<Map<String, dynamic>> forkBookRequest(int id) async =>
      Map<String, dynamic>.from(await _boGet('/book-requests/$id') as Map);

  /// The picture at BookOrbit's API [path], or null when it has none.
  Future<Uint8List?> forkCoverBytes(String path) async {
    final r = await _authGet(Uri.parse('$_v1$path'));
    return r.statusCode == 200 && r.bodyBytes.isNotEmpty ? r.bodyBytes : null;
  }
}
