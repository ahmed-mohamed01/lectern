import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../scoped_prefs.dart';
import '../user_account_service.dart';
import 'fork_settings.dart';
import 'narration_words.dart';

/// Shown where a restore brings accounts back. BookOrbit rotates refresh
/// tokens and revokes the whole session when an old one is replayed, so a
/// restored login that another app still holds makes the two sign each other out.
const String forkRestoreAccountsWarning =
    'Sign in fresh, or remove the other app after restoring: two apps sharing '
    'one login sign each other out.';

/// Key of the fork's section in the backup JSON. Backups without it (older
/// ones, and official Absorb ones) restore exactly as before.
const String forkBackupKey = 'fork';

enum _Kind { boolean, integer, decimal, text, texts }

/// Only user choices made in the fork's own settings. Left out on purpose:
/// caches (fork_library_snapshot_*, fork_serverCoverShapes, fork_stats_weeks,
/// fork_plain_percents, forkThemeUnsent), per-book and per-voice picks
/// (fork_tts_book_*, fork_tts_voice_*) and fork_bt_offsets, which name this
/// phone's Bluetooth devices.
const _globalKeys = <String, _Kind>{
  // Haptics (global).
  'fork_haptics_enabled': _Kind.boolean,
  'fork_haptics_level': _Kind.text,
  'fork_haptics_home_ticks': _Kind.boolean,
  'fork_haptics_edge_bump': _Kind.boolean,
  'fork_haptics_taps': _Kind.boolean,
  'fork_haptics_library_ticks': _Kind.boolean,
  // Match Bluetooth delay switch (global).
  'fork_bt_auto_offset': _Kind.boolean,
  // Guide tab layout (global).
  'fork_guide_entry_tab': _Kind.text,
  'fork_guide_folded_sections': _Kind.texts,
};

/// Per account, like upstream's scoped settings.
const _scopedKeys = <String, _Kind>{
  // Look: corners, sheets, Home layout, watchlist views.
  'fork_corner_style': _Kind.text,
  'fork_sheet_open': _Kind.text,
  'fork_home_hide_widgets': _Kind.boolean,
  'fork_home_cover_size': _Kind.text,
  'fork_home_show_titles': _Kind.boolean,
  'fork_home_show_authors': _Kind.boolean,
  'fork_watchlist_view': _Kind.text,
  'fork_watchlist_cover': _Kind.text,
  // Read along and text to speech.
  'fork_read_along_style': _Kind.text,
  'fork_tts_enabled': _Kind.boolean,
  'fork_tts_engine': _Kind.text,
  'fork_tts_speed': _Kind.decimal,
  // Fork switches in Settings.
  'forkOwnCoverShapes': _Kind.boolean,
  'forkSingleBookSeriesAsBooks': _Kind.boolean,
  'forkStillListeningCheck': _Kind.boolean,
  'forkUnattendedEndGuard': _Kind.boolean,
  'forkUnattendedMinutes': _Kind.integer,
  'forkUnattendedNightOnly': _Kind.boolean,
  'forkUnattendedNightStart': _Kind.integer,
  'forkUnattendedNightEnd': _Kind.integer,
  // Which BookOrbit notifications the phone shows.
  'fork_notify_releases': _Kind.boolean,
  'fork_notify_ready': _Kind.boolean,
  'fork_notify_attention': _Kind.boolean,
  'fork_notify_requests': _Kind.boolean,
  'fork_notify_guides': _Kind.boolean,
  'fork_notify_readAlongs': _Kind.boolean,
  'fork_notify_achievements': _Kind.boolean,
  'fork_notify_imports': _Kind.boolean,
  'fork_notify_server': _Kind.boolean,
  // Theme: choices and saved themes.
  'forkThemePrefs': _Kind.text,
  'forkThemeFromCover': _Kind.boolean,
  'forkThemeFollowBookOrbit': _Kind.boolean,
  'forkThemeAbsorbBackground': _Kind.text,
  'forkThemeAbsorbLook': _Kind.boolean,
  'forkThemeSaved': _Kind.text,
  'forkThemeType': _Kind.text,
  'forkThemeTint': _Kind.text,
};

/// Left out of settings sync, though a backup keeps them: which speech engine
/// works and how Bluetooth delays are matched belong to the phone, as
/// upstream's transcription and Bluetooth settings do.
const _deviceOnlyKeys = {'fork_tts_engine', 'fork_bt_auto_offset'};

/// Drops what stays on the device from the fork's section of [payload].
void forkTrimSynced(Map<String, dynamic> payload) {
  final section = payload[forkBackupKey];
  if (section is! Map) return;
  for (final part in section.values) {
    if (part is Map) part.removeWhere((k, _) => _deviceOnlyKeys.contains(k));
  }
}

Object? _read(SharedPreferences prefs, String key, _Kind kind) {
  final v = prefs.get(key);
  return switch (kind) {
    _Kind.boolean => v is bool ? v : null,
    _Kind.integer => v is int ? v : null,
    _Kind.decimal => v is double ? v : null,
    _Kind.text => v is String ? v : null,
    _Kind.texts => v is List ? prefs.getStringList(key) : null,
  };
}

Future<void> _write(
  SharedPreferences prefs,
  String key,
  _Kind kind,
  Object? v,
) async {
  switch (kind) {
    case _Kind.boolean:
      if (v is bool) await prefs.setBool(key, v);
    case _Kind.integer:
      if (v is int) await prefs.setInt(key, v);
    case _Kind.decimal:
      if (v is num) await prefs.setDouble(key, v.toDouble());
    case _Kind.text:
      if (v is String) await prefs.setString(key, v);
    case _Kind.texts:
      if (v is List && v.every((e) => e is String)) {
        await prefs.setStringList(key, v.cast<String>());
      }
  }
}

/// The fork's settings as plain JSON, for one key of the backup.
Future<Map<String, dynamic>> forkBackupExport() async {
  final prefs = await SharedPreferences.getInstance();
  final scope = UserAccountService().activeScopeKey;
  Map<String, dynamic> pick(
    Map<String, _Kind> keys,
    String Function(String) at,
  ) => {
    for (final e in keys.entries)
      if (_read(prefs, at(e.key), e.value) case final v?) e.key: v,
  };
  return {
    'global': pick(_globalKeys, (k) => k),
    'scoped': pick(_scopedKeys, (k) => ScopedPrefs.keyForScope(scope, k)),
  };
}

/// Writes the fork's section of [backup], if it has one, then re-reads what
/// the running app holds in memory. Run after the accounts are restored so
/// the scope is the restored account's. Unknown keys and wrong types are skipped.
Future<void> forkBackupImport(
  Map<String, dynamic> backup, {
  bool reload = true,
}) async {
  final section = backup[forkBackupKey];
  if (section is! Map) return;
  final prefs = await SharedPreferences.getInstance();
  final scope = UserAccountService().activeScopeKey;
  Future<void> apply(
    Object? values,
    Map<String, _Kind> keys,
    String Function(String) at,
  ) async {
    if (values is! Map) return;
    for (final e in keys.entries) {
      await _write(prefs, at(e.key), e.value, values[e.key]);
    }
  }

  await apply(section['global'], _globalKeys, (k) => k);
  await apply(
    section['scoped'],
    _scopedKeys,
    (k) => ScopedPrefs.keyForScope(scope, k),
  );
  if (!reload) return;
  try {
    await ForkSettings.load();
    await ForkReadAlongStyle.load();
  } catch (e) {
    debugPrint('[ForkBackup] reload failed: $e');
  }
}

/// The shared-login warning when the backup brings back real accounts (a
/// setup file holds a fresh key, which is safe to share), else nothing.
Widget forkRestoreWarning(Map<String, dynamic> backup) {
  final accounts = backup['accounts'];
  if (accounts is! List || accounts.isEmpty || backup['setup'] == true) {
    return const SizedBox.shrink();
  }
  return const Padding(
    padding: EdgeInsets.only(top: 12),
    child: Text(forkRestoreAccountsWarning, style: TextStyle(fontSize: 12)),
  );
}

/// [content] of a restore dialog with [forkRestoreWarning] under it.
Widget forkRestoreContent(Map<String, dynamic> backup, Widget content) =>
    Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [content, forkRestoreWarning(backup)],
    );
