import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../main.dart' show rootNavigatorKey;

// Fork-owned: the question a new sign-in gets when BookOrbit holds a copy of
// the account's Lectern settings. Asked by ForkBoSettingsSync's first sync.
// See FORK_NOTES.md.

const kForkRestoreSettingsTitle = 'Restore your Lectern settings?';
const kForkRestoreSettingsYes = 'Restore';
const kForkRestoreSettingsNo = 'Start fresh';
const _body =
    'Restore brings them to this device and keeps them in sync. Start fresh '
    'keeps the default settings here, with sync off.\n\n'
    'This is only about the app. Your BookOrbit settings and reading '
    'progress stay as they are either way.';

const kForkTurnOnSyncTitle = 'Which settings do you want to keep?';
const kForkTurnOnSyncStored = 'Use BookOrbit copy';
const kForkTurnOnSyncMine = 'Use this device';
const _turnOnBody =
    'The ones you keep replace the others, and your synced devices follow. '
    'Your BookOrbit settings and reading progress stay as they are either way.';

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
}) async {
  var calm = 0;
  while (calm < _calmPolls) {
    await Future<void>.delayed(_poll);
    if (!await wanted()) return null;
    calm = _homeOnTop() ? calm + 1 : 0;
  }
  final context = rootNavigatorKey.currentContext;
  if (context == null || !context.mounted) return null;
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ForkRestoreSettingsDialog(device: device, savedAt: savedAt),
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
      content: SingleChildScrollView(
        child: Text('${_stored(context, device, savedAt)}\n\n$_turnOnBody'),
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

/// "BookOrbit has a copy of your app settings from Pixel 9, saved 9 Dec 2026."
String _stored(BuildContext context, String? device, DateTime? at) {
  final from = device == null ? '' : ' from $device';
  final locale = Localizations.localeOf(context).toString();
  final when = at == null
      ? ''
      : ', saved ${DateFormat('d MMM yyyy', locale).format(at.toLocal())}';
  return 'BookOrbit has a copy of your app settings$from$when.';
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
        content: SingleChildScrollView(
          child: Text('${_stored(context, device, savedAt)}\n\n$_body'),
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
