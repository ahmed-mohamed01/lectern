import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../l10n/app_localizations.dart';
import '../../services/fork/settings_sync_bookorbit.dart';
import '../../services/fork/settings_sync_copies.dart';
import '../../services/user_account_service.dart';
import '../../utils/file_size.dart';
import '../adaptive_modal.dart';
import '../overlay_toast.dart';

const _title = 'Restore an earlier copy';
const _confirmTitle = 'Restore this copy?';
const _confirmBody =
    'This replaces the settings on this device, and your other devices take it '
    "on their next sync. Logins, downloads and this device's own settings stay "
    'as they are.';
const _loading = 'Loading settings copies…';
const _empty = 'No settings copies yet';
const _loadError = 'Could not load settings copies from BookOrbit';
const _latest = 'Latest';
const _restoring = 'Restoring settings…';
const _deleteTitle = 'Delete this copy?';
const _deleteBody =
    "It is removed from BookOrbit and can't be brought back. The settings on "
    'your devices stay as they are.';
const _deleting = 'Deleting copy…';
const _deleteFailed = 'Could not delete this settings copy';

class ForkSettingsCopiesTile extends StatefulWidget {
  const ForkSettingsCopiesTile({
    super.key,
    required this.onSyncChanged,
    this.enabled = true,
  });

  final Future<void> Function() onSyncChanged;
  final bool enabled;

  @override
  State<ForkSettingsCopiesTile> createState() => _ForkSettingsCopiesTileState();
}

class _ForkSettingsCopiesTileState extends State<ForkSettingsCopiesTile> {
  @override
  void initState() {
    super.initState();
    ForkBoSettingsSync.sourceChanged.addListener(_refresh);
  }

  @override
  void dispose() {
    ForkBoSettingsSync.sourceChanged.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => unawaited(widget.onSyncChanged());

  void _open() {
    final scope = UserAccountService().activeScopeKey;
    unawaited(
      showAdaptiveActionMenu<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        desktopScrollWrap: false,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (_) => _SettingsCopiesSheet(
          load: () => ForkBoSettingsSync.versions(scope),
          restore: (id) => _restore(scope, id),
          delete: (id) => ForkBoSettingsSync.deleteVersion(scope, id),
        ),
      ),
    );
  }

  Future<ForkSettingsRestoreResult> _restore(String scope, int id) async {
    final result = UserAccountService().activeScopeKey == scope
        ? await ForkBoSettingsSync.restoreVersion(id)
        : const ForkSettingsRestoreResult(
            ForkSettingsRestoreOutcome.failed,
            problem: kForkBoSyncNotReady,
          );
    if (!mounted) return result;
    _refresh();
    showOverlayToast(
      context,
      result.describe(),
      icon: result.outcome == ForkSettingsRestoreOutcome.failed
          ? Icons.error_outline_rounded
          : Icons.check_circle_outline_rounded,
    );
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    return Card(
      elevation: 0,
      color: colors.surfaceContainerHigh,
      shape: shape,
      child: ListTile(
        leading: Icon(Icons.history_rounded, color: colors.primary),
        title: const Text(_title),
        trailing: Icon(
          Icons.chevron_right_rounded,
          color: colors.onSurfaceVariant,
        ),
        shape: shape,
        enabled: widget.enabled,
        onTap: widget.enabled ? _open : null,
      ),
    );
  }
}

class _SettingsCopiesSheet extends StatefulWidget {
  const _SettingsCopiesSheet({
    required this.load,
    required this.restore,
    required this.delete,
  });

  final Future<List<ForkSettingsVersion>> Function() load;
  final Future<ForkSettingsRestoreResult> Function(int id) restore;
  final Future<void> Function(int id) delete;

  @override
  State<_SettingsCopiesSheet> createState() => _SettingsCopiesSheetState();
}

class _SettingsCopiesSheetState extends State<_SettingsCopiesSheet> {
  List<({int id, String title, String detail})>? _rows;
  String? _error;
  String? _working;
  bool get _busy => _working != null;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final versions = await widget.load();
      if (!mounted) return;
      final date = DateFormat(
        'd MMM, HH:mm',
        Localizations.localeOf(context).toString(),
      );
      final rows = [
        for (final copy in versions)
          (
            id: copy.id,
            title: copy.label,
            detail:
                '${date.format(copy.createdAt.toLocal())} · ${formatFileSize(copy.bytes)}',
          ),
      ];
      setState(() => _rows = rows);
    } on ForkBoSyncDisabledException {
      if (!mounted) return;
      setState(() {
        _rows = null;
        _error = kForkBoSyncOffTitle;
      });
    } catch (_) {
      if (mounted) setState(() => _error = _loadError);
    }
  }

  Future<bool> _ask(String title, String body, String action) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(AppLocalizations.of(dialogContext)!.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return mounted && confirmed == true;
  }

  Future<void> _delete(({int id, String title, String detail}) row) async {
    final id = row.id;
    final action = AppLocalizations.of(context)!.delete;
    if (!await _ask(
      _deleteTitle,
      '${row.title}\n${row.detail}\n\n$_deleteBody',
      action,
    ))
      return;
    setState(() => _working = _deleting);
    try {
      await widget.delete(id);
      if (!mounted) return;
      setState(() => _rows = [...?_rows?.where((row) => row.id != id)]);
    } catch (_) {
      if (!mounted) return;
      showOverlayToast(
        context,
        _deleteFailed,
        icon: Icons.error_outline_rounded,
      );
      // It may be gone already, deleted on the web or another device.
      await _load();
    }
    if (mounted) setState(() => _working = null);
  }

  Future<void> _confirm(int id) async {
    final action = AppLocalizations.of(context)!.restore;
    if (!await _ask(_confirmTitle, _confirmBody, action)) return;
    setState(() => _working = _restoring);
    final result = await widget.restore(id);
    if (!mounted) return;
    if (result.outcome == ForkSettingsRestoreOutcome.failed) {
      setState(() => _working = null);
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = _rows;
    final status = _error ?? (rows == null ? _loading : _empty);
    return SizedBox(
      height: math.min(440, MediaQuery.sizeOf(context).height * 0.58),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _working ?? _title,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: rows == null || rows.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(status, textAlign: TextAlign.center),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        return ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          title: Text(row.title),
                          subtitle: Text(row.detail),
                          trailing: index == 0
                              ? const Text(_latest)
                              : IconButton(
                                  tooltip:
                                      '${AppLocalizations.of(context)!.delete}: '
                                      '${row.title}, ${row.detail}',
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                  ),
                                  onPressed: _busy ? null : () => _delete(row),
                                ),
                          enabled: !_busy,
                          onTap: _busy ? null : () => _confirm(row.id),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
