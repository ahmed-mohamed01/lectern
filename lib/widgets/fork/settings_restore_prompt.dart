import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../main.dart' show rootNavigatorKey;

// Fork-owned: the question a new sign-in gets when BookOrbit holds a copy of
// the account's Lectern settings. Asked by ForkBoSettingsSync's first sync.
// See FORK_NOTES.md.

const kForkRestoreSettingsTitle = 'Restore your settings?';
const kForkRestoreSettingsYes = 'Restore';
const kForkRestoreSettingsNo = 'Start fresh';
const _intro = 'Lectern settings from another device are saved on BookOrbit.';
const _note =
    'Restoring keeps this device in sync. Reading progress is not affected.';

const kForkBackUpSettingsTitle = 'Back up your settings?';
const kForkBackUpSettingsYes = 'Back up';
const kForkBackUpSettingsNo = 'Not now';
const _backUpIntro =
    'Save your Lectern settings on BookOrbit, so your other devices can '
    'restore them and stay in sync.';
const _backUpNote =
    'Reading progress is not affected. You can change this later in '
    'Settings > Backup and sync.';

const kForkTurnOnSyncTitle = 'Which settings do you want to keep?';
const kForkTurnOnSyncStored = 'Use BookOrbit copy';
const kForkTurnOnSyncMine = 'Use this device';
const _turnOnIntro = 'BookOrbit already has a copy of your Lectern settings.';
const _turnOnNote =
    'The ones you keep replace the others on every synced device. Reading '
    'progress is not affected.';

const _poll = Duration(milliseconds: 500);

/// How many polls in a row Home must be on top first: the sign-in page closes
/// and the welcome dialog opens within about a second of signing in, and
/// neither should land on this one or close it.
const _calmPolls = 4;

/// Asks once Home is on screen with nothing over it. True to restore, false
/// to start fresh, null when [wanted] says the question no longer applies.
Future<bool?> forkAskRestoreSettings({
  String? device,
  DateTime? savedAt,
  required Future<bool> Function() wanted,
}) => forkAskOnCalmHome(
  wanted,
  (_) => ForkRestoreSettingsDialog(device: device, savedAt: savedAt),
);

/// Asks a new sign-in with nothing stored on BookOrbit whether to start
/// backing up. True to back up, false for not now, null when [wanted] says
/// the question no longer applies.
Future<bool?> forkAskBackUpSettings({
  required Future<bool> Function() wanted,
}) => forkAskOnCalmHome(wanted, (_) => const ForkBackUpSettingsDialog());

/// Shows [dialog] once Home has been on top, with nothing over it, for
/// [calmPolls] polls in a row, and [busy] (when given) is false. Null when
/// [wanted] turns false first.
Future<bool?> forkAskOnCalmHome(
  Future<bool> Function() wanted,
  WidgetBuilder dialog, {
  int calmPolls = _calmPolls,
  bool Function()? busy,
}) async {
  var calm = 0;
  while (calm < calmPolls) {
    await Future<void>.delayed(_poll);
    if (!await wanted()) return null;
    calm = _homeOnTop() && !(busy?.call() ?? false) ? calm + 1 : 0;
  }
  final context = rootNavigatorKey.currentContext;
  if (context == null || !context.mounted) return null;
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: dialog,
  );
}

bool _homeOnTop() {
  Route<dynamic>? top;
  rootNavigatorKey.currentState?.popUntil((route) {
    top = route;
    return true;
  });
  return top?.isFirst ?? false;
}

/// Asks which settings win when sync is switched on and BookOrbit already
/// holds a copy. True for the stored copy, false for this device's, null to
/// leave sync off.
Future<bool?> forkAskTurnOnSync({String? device, DateTime? savedAt}) async {
  final context = rootNavigatorKey.currentContext;
  if (context == null || !context.mounted) return null;
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text(kForkTurnOnSyncTitle),
      content: _ForkStoredCopyBody(
        intro: _turnOnIntro,
        note: _turnOnNote,
        device: device,
        savedAt: savedAt,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text(kForkTurnOnSyncMine),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text(kForkTurnOnSyncStored),
        ),
      ],
    ),
  );
}

/// "Saved today", "Saved yesterday" or "Saved 9 Dec 2026"; null without a
/// date.
String? forkSavedLabel(DateTime? at, {DateTime? now, String? locale}) {
  if (at == null) return null;
  final local = at.toLocal();
  final today = now ?? DateTime.now();
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(local.year, local.month, local.day)).inDays;
  if (days == 0) return 'Saved today';
  if (days == 1) return 'Saved yesterday';
  return 'Saved ${DateFormat('d MMM yyyy', locale).format(local)}';
}

/// A short line, the stored copy as a card (device and date), then a quiet
/// note: the facts that matter first, the reassurance last.
class _ForkStoredCopyBody extends StatelessWidget {
  const _ForkStoredCopyBody({
    required this.intro,
    required this.note,
    this.device,
    this.savedAt,
  });

  final String intro;
  final String note;
  final String? device;
  final DateTime? savedAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final saved = forkSavedLabel(
      savedAt,
      locale: Localizations.localeOf(context).toString(),
    );
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(intro, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.smartphone_rounded, size: 22, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device ?? 'Another device',
                        style: theme.textTheme.titleSmall,
                      ),
                      if (saved != null)
                        Text(
                          saved,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            note,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class ForkRestoreSettingsDialog extends StatelessWidget {
  const ForkRestoreSettingsDialog({super.key, this.device, this.savedAt});

  final String? device;
  final DateTime? savedAt;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(kForkRestoreSettingsTitle),
        content: _ForkStoredCopyBody(
          intro: _intro,
          note: _note,
          device: device,
          savedAt: savedAt,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(kForkRestoreSettingsNo),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text(kForkRestoreSettingsYes),
          ),
        ],
      ),
    );
  }
}

class ForkBackUpSettingsDialog extends StatelessWidget {
  const ForkBackUpSettingsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(kForkBackUpSettingsTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_backUpIntro, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 16),
              Text(
                _backUpNote,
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
            child: const Text(kForkBackUpSettingsNo),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text(kForkBackUpSettingsYes),
          ),
        ],
      ),
    );
  }
}
