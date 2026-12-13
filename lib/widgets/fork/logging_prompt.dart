import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../main.dart' show rootNavigatorKey;
import '../../services/fork/settings_sync_bookorbit.dart';
import '../../services/log_service.dart';
import '../../l10n/app_localizations.dart';
import '../../screens/settings_search_index.dart' show SettingSearchEntry;
import '../../services/player_settings.dart';
import 'settings_restore_prompt.dart' show forkAskOnCalmHome;

// Fork-owned: Lectern asks at sign-in whether to keep logs, instead of
// upstream's beta builds switching them on and saying so after. The Logs
// group (switch, export, clear) moves from Issues & Support to Advanced.
// See FORK_NOTES.md.

/// Skips upstream's beta default (`BetaLoggingNotice.applyDefault`).
const kForkAskLogging = true;

/// Shows the Logs group under Advanced instead of Issues & Support.
const kForkLogsInAdvanced = true;

const kForkLoggingTitle = 'Turn on logs?';
const kForkLoggingYes = 'Turn on';
const kForkLoggingNo = 'No thanks';
const _intro =
    'Logs record what the app does, which helps track down a problem if '
    'something goes wrong.';
const _note =
    'They stay on this device. Nothing is shared unless you export and send '
    'the file yourself. You can change this in Settings > Advanced.';

const _askedKey = 'fork_logging_asked';

/// Asks this device's question; replaced in tests.
@visibleForTesting
Future<bool?> Function({required Future<bool> Function() wanted})
forkAskLogging = _ask;

Future<bool?> _ask({required Future<bool> Function() wanted}) =>
    forkAskOnCalmHome(
      wanted,
      (_) => const ForkLoggingDialog(),
      // Longer than the settings question's wait, and never while it is up
      // or waiting to come up, so that one goes first.
      calmPolls: 8,
      busy: () => ForkBoSettingsSync.asking,
    );

/// Runs at every sign-in. Asks once per device, and never when logging was
/// already switched either way. Yes starts capturing at once.
Future<void> forkAskLoggingOnce() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    Future<bool> wanted() async =>
        prefs.getBool(_askedKey) != true &&
        !await PlayerSettings.loggingChosen();
    // No app on screen (a background sign-in, or a test): nothing to ask on.
    if (rootNavigatorKey.currentContext == null || !await wanted()) return;
    final on = await forkAskLogging(wanted: wanted);
    if (on == null || !await wanted()) return;
    await prefs.setBool(_askedKey, true);
    await PlayerSettings.setLoggingEnabled(on);
    if (on && !LogService().enabled) await LogService().init(true);
    debugPrint('[Logs] turned ${on ? 'on' : 'off'} at sign-in');
  } catch (e) {
    debugPrint('[Logs] sign-in question skipped: ${e.runtimeType}');
  }
}

class ForkLoggingDialog extends StatelessWidget {
  const ForkLoggingDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(kForkLoggingTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_intro, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 16),
              Text(
                _note,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(kForkLoggingNo),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text(kForkLoggingYes),
          ),
        ],
      ),
    );
  }
}

/// Settings search sends the three Logs rows to Advanced, where the group is
/// shown, rather than to Issues & Support.
List<SettingSearchEntry> forkMoveLogEntries(
  List<SettingSearchEntry> entries,
  BuildContext context,
) {
  if (!kForkLogsInAdvanced) return entries;
  final l = AppLocalizations.of(context)!;
  final logs = {l.enableLogging, l.sendLogs, l.clearLogs};
  return [
    for (final e in entries)
      e.sectionId == 'Issues & Support' && logs.contains(e.title)
          ? SettingSearchEntry('Advanced', l.sectionAdvanced, e.title, e.extras)
          : e,
  ];
}
