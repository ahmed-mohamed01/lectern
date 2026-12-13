import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../main.dart' show applyAppearanceFromPrefs;
import '../../services/fork/fork_settings.dart';
import '../../services/fork/settings_sync_bookorbit.dart';
import '../../widgets/fork/logging_prompt.dart';

// Fork-owned: called from AuthProvider._onAccountActivated, which every
// sign-in path runs. See FORK_NOTES.md.

/// Gets the app ready for the newly signed-in account: marks an account that
/// is new to this device, then reads its own fork settings and wears its look
/// (theme, light or dark mode, colours, shapes). Upstream re-applies the look
/// on a switch between saved accounts but not on signing in to a new one, so
/// the app kept the previous account's, and theme sync could then save that
/// theme to the new account.
Future<void> forkApplyAccountLook() async {
  // First, while a new account has nothing saved here yet.
  await ForkBoSettingsSync.noteSignIn();
  try {
    await ForkSettings.load();
  } catch (e) {
    debugPrint('[Auth] Fork settings not loaded after sign-in: $e');
  }
  try {
    await applyAppearanceFromPrefs();
  } catch (e) {
    debugPrint('[Auth] Appearance not applied after sign-in: $e');
  }
  // Waits for Home, then asks once per device.
  unawaited(forkAskLoggingOnce());
}
