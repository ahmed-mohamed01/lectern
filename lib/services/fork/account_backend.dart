import 'package:shared_preferences/shared_preferences.dart';

import '../server_backend.dart';
import '../user_account_service.dart';

// Fork-owned: which kind of server the signed-in account is on. The fork's own
// defaults are for BookOrbit; on Audiobookshelf the app starts as upstream's.
// See FORK_NOTES.md.

/// The signed-in account's server type from the saved accounts, or null when
/// no account is active yet.
ServerBackend? forkActiveBackend() {
  final scope = UserAccountService().activeScopeKey;
  if (scope.isEmpty) return null;
  for (final a in UserAccountService().accounts) {
    if (a.scopeKey == scope) return a.backend;
  }
  return null;
}

/// Whether the signed-in account is on BookOrbit.
bool forkOnBookOrbit() => forkActiveBackend()?.isBookOrbit ?? false;

/// Whether the account is on Audiobookshelf. At launch the saved session
/// answers before the accounts are read, so the first frame is right too.
/// False when nobody is signed in.
Future<bool> forkOnAudiobookshelf() async {
  final backend = forkActiveBackend();
  if (backend != null) return !backend.isBookOrbit;
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getString('server_url') == null) return false;
  return !ServerBackend.fromKey(
    prefs.getString(ServerBackend.prefsKey),
  ).isBookOrbit;
}
