// Fork-owned: a tap on a BookOrbit notification in Android's shade opens
// what it is about (its book, Book requests, the Book Dock, Awards, the
// Watchlist's releases), or the notifications sheet when it leads nowhere. The hook is
// one line in episode_notification_service.dart. See FORK_NOTES.md.
import 'dart:async';

import 'package:provider/provider.dart';

import '../../main.dart' show rootNavigatorKey;
import '../../providers/auth_provider.dart';
import '../../providers/library_provider.dart';
import '../../screens/app_shell.dart' show AppShell;
import '../../services/fork/phone_notifications.dart';
import '../../services/user_account_service.dart';
import 'notifications_sheet.dart';

/// Takes a tap when [payload] is a BookOrbit notification's; false leaves it
/// to upstream's handling.
bool forkHandleNotificationTap(String? payload) {
  final tapped = forkParseNotificationPayload(payload);
  if (tapped == null) return false;
  unawaited(_open(tapped));
  return true;
}

Future<void> _open(ForkTappedNotification tapped) async {
  // A tap can start the app: wait for the account and the shell, which the
  // requests, Awards and Watchlist pages open in.
  for (var i = 0; i < 120; i++) {
    final context = rootNavigatorKey.currentContext;
    if (context != null && context.mounted && AppShell.forkIsUp) {
      final auth = context.read<AuthProvider>();
      if (!auth.isLoading) {
        final api = auth.apiService;
        if (!auth.isAuthenticated || !auth.isBookOrbit || api == null) return;
        // The Watchlist and Book Dock are only there once the libraries are.
        if (forkIsReleaseNotification(tapped.notification) ||
            forkIsDockNotification(tapped.notification)) {
          await context.read<LibraryProvider>().waitForActiveAccountReady();
          if (!context.mounted) return;
        }
        // Opened, so it is gone, and the header with it when it was the last.
        unawaited(forkClearShade(only: tapped.notification.id));
        if (tapped.scope != UserAccountService().activeScopeKey ||
            !ForkNotifications.follow(context, api, tapped.notification)) {
          ForkNotifications.open(context);
        }
        return;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}
