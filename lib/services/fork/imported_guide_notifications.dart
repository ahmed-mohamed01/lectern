part of '../server_notifications.dart';

const _forkImportedGuideMeta = {
  // Types upstream's table lacks, so their category, and with it their icon
  // and whether they count as a problem, is BookOrbit's.
  'monitored_release_available': ('monitored', NotificationSeverity.success),
  'web_serial_completed': ('webSerials', NotificationSeverity.success),
  'web_serial_completed_with_gaps': (
    'webSerials',
    NotificationSeverity.warning,
  ),
  'web_serial_failed': ('webSerials', NotificationSeverity.error),
  'story_guides_imported': ('storyGuides', NotificationSeverity.success),
  'story_guides_imported_needs_review': (
    'storyGuides',
    NotificationSeverity.warning,
  ),
};

const _importedGuidesPath = '/jobs/imported-guides';
const _importedGuidesLink = NotificationLink(
  NotificationLinkKind.importedGuides,
);

Uri? forkImportedGuidesUri(String serverUrl) {
  final base = Uri.tryParse(serverUrl);
  if (base == null ||
      base.host.isEmpty ||
      !const {'http', 'https'}.contains(base.scheme)) {
    return null;
  }
  final prefix = base.path.replaceFirst(RegExp(r'/+$'), '');
  return Uri(
    scheme: base.scheme,
    host: base.host,
    port: base.hasPort ? base.port : null,
    path: '$prefix$_importedGuidesPath',
  );
}
