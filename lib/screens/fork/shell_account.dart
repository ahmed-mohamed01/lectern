part of '../app_shell.dart';

// Fork: opens the Settings tab's account sheet (switch account, server
// connection, sign out) from anywhere, as the desktop sidebar's account
// button does, for Home's corner menu. Hooked by `AppShell.forkOpenAccountMenu`.
// See FORK_NOTES.md.

extension _ForkShellAccount on _AppShellState {
  void _forkOpenAccountMenu() {
    final wasBuilt = _pages[4] != null;
    _ensurePageBuilt(4);
    // ignore: invalid_use_of_protected_member
    if (!wasBuilt) setState(() {});
    var attempts = 0;
    void open() {
      if (!mounted) return;
      final settings = _settingsKey.currentState;
      if (settings != null) {
        settings.showAccountMenu();
      } else if (++attempts < 10) {
        WidgetsBinding.instance.addPostFrameCallback((_) => open());
      }
    }

    open();
  }
}

/// Fork: the Watchlist's Recent releases on the Library tab, for a
/// release notification. Does nothing when the account has no Watchlist.
void forkOpenWatchlistReleases(BuildContext context) {
  final inst = _AppShellState._instance;
  final lib = context.read<LibraryProvider>();
  if (inst == null || !lib.libraries.any((l) => l['id'] == ApiService.watchlistLibraryId)) return;
  forkRequestsClose();
  if (lib.selectedLibraryId != ApiService.watchlistLibraryId) {
    unawaited(lib.selectLibrary(ApiService.watchlistLibraryId));
  }
  unawaited(inst._applyLibraryFilterAfterPaneReset((s) => s.forkShowWatchlistReleases()));
}

/// Fork: whether the account's libraries, once loaded, include the Book Dock.
bool forkHasBookDock(BuildContext context) =>
    context.read<LibraryProvider>().libraries.any((l) => l['id'] == ApiService.bookDockLibraryId);

/// Fork: the Book Dock on the Library tab, for a notification about files
/// waiting there. False when the account has no Book Dock.
bool forkOpenBookDock(BuildContext context) {
  final inst = _AppShellState._instance;
  final lib = context.read<LibraryProvider>();
  if (inst == null || !forkHasBookDock(context)) return false;
  forkRequestsClose();
  if (lib.selectedLibraryId != ApiService.bookDockLibraryId) {
    unawaited(lib.selectLibrary(ApiService.bookDockLibraryId));
  }
  unawaited(inst._applyLibraryFilterAfterPaneReset((_) {}));
  return true;
}

/// Fork: Book requests on the Library tab (on My requests when [openList],
/// else on the search started with [query]), for every place that opened
/// `BookRequestsScreen`. Sheets and pages over the shell close first. Null
/// when there is no shell or the server is not BookOrbit, so upstream's
/// screen opens instead.
Future<void>? forkOpenRequestsInLibrary(BuildContext context, {String query = '', bool openList = false}) {
  final inst = _AppShellState._instance;
  final auth = context.read<AuthProvider>();
  if (inst == null || auth.apiService is! BookOrbitApiService) return null;
  forkRequestsOpen(auth.serverUrl, auth.userId, query: query, openList: openList);
  Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  return inst._applyLibraryFilterAfterPaneReset((s) => s.forkShowRequests());
}
