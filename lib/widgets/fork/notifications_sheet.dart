// Fork-owned: BookOrbit's notifications in the same sheet as a Home shelf's,
// the app's one place for them. Home's bell opens it, and so do the in-app
// toast for a new notification and a tap on its phone notification (one
// line each in server_notifications_screen.dart and
// episode_notification_service.dart), so upstream's Notifications page
// (`ServerNotificationsScreen`) is never opened; it stays in the tree
// untouched to keep merges clean. New text is plain constants. See
// FORK_NOTES.md.
import 'dart:async';

import 'package:flutter/material.dart';
import 'theme/surfaces.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../../main.dart' show rootNavigatorKey;
import '../../providers/auth_provider.dart';
import '../../screens/app_shell.dart' show forkHasBookDock, forkOpenBookDock, forkOpenWatchlistReleases;
import '../../screens/book_requests_screen.dart';
import '../../screens/fork/awards_view.dart';
import '../../screens/server_notifications_screen.dart' show NotificationSettingsSheet, notificationTimeAgo;
import '../../services/api_service.dart';
import '../../services/bookorbit_notification_socket.dart';
import '../../services/fork/phone_notifications.dart';
import '../../services/server_notifications.dart';
import '../book_detail_sheet.dart' show showBookDetailSheet;
import '../overlay_toast.dart';
import 'shelf_sheet_frame.dart';

const _openImportedGuidesFailed = "Couldn't open BookOrbit's imported guides.";

/// The notifications kept between openings, so the sheet opens whole and
/// refreshes in place, and the one way to open them.
class ForkNotifications {
  ForkNotifications._();

  static const _pageSize = 30;

  static ApiService? _api;
  static List<ServerNotification>? _items;
  static int _total = 0;

  /// The account whose last fetch failed, so its sheet says so instead of
  /// loading forever.
  static ApiService? _failedFor;

  /// Bumped by every change made in the sheet; a fetch that started before
  /// one is older than the list and is dropped.
  static int _edits = 0;

  static int _openSheets = 0;

  /// The account the last fetch was asked for; a late answer for an
  /// account signed out since is dropped.
  static ApiService? _latest;

  /// Whether the sheet is open, so the toast for a new one stays quiet.
  static bool get isOpen => _openSheets > 0;

  static Future<void> openImportedGuides(BuildContext context, ApiService api) async {
    final uri = forkImportedGuidesUri(api.baseUrl);
    try {
      if (uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {
      // Fall through to the same message as an unavailable browser.
    }
    if (!context.mounted) return;
    showOverlayToast(context, _openImportedGuidesFailed, icon: Icons.error_outline_rounded);
  }

  /// Whether each account may see notifications (BookOrbit's
  /// notification_access, not a demo account), once asked.
  static final allowed = Expando<bool>();

  /// Bumped whenever the kept list changes.
  static final changed = ValueNotifier<int>(0);

  /// The kept list for [current], or null when it has none yet.
  static List<ServerNotification>? itemsFor(ApiService? current) => identical(_api, current) ? _items : null;

  /// Whether a fetch that started at [edits] for [api] is still current.
  static bool _current(ApiService api, int edits) => edits == _edits && identical(_latest, api);

  /// Fetches the first page again, keeping any pages loaded below it.
  static Future<void> refresh(ApiService api) async {
    _latest = api;
    final started = _edits;
    final page = await api.serverNotifications(limit: _pageSize);
    if (!_current(api, started)) return;
    if (page == null) {
      if (itemsFor(api) == null) _failedFor = api;
      changed.value++;
      return;
    }
    final kept = itemsFor(api) ?? const <ServerNotification>[];
    final ids = {for (final n in page.items) n.id};
    _api = api;
    _items = [
      ...page.items,
      if (kept.length > page.items.length) ...kept.skip(page.items.length).where((n) => !ids.contains(n.id)),
    ];
    _total = page.total;
    _failedFor = null;
    changed.value++;
    unawaited(forkTidyShade(_items!, _total));
  }

  static void _keep(ApiService api, List<ServerNotification> items, int total) {
    _edits++;
    _api = api;
    _latest = api;
    _items = items;
    _total = total;
    changed.value++;
    unawaited(forkTidyShade(items, total));
  }

  /// Opens what [n] is about and marks it read, for a tap on its phone
  /// notification. False when it leads nowhere in the app.
  static bool follow(BuildContext app, ApiService api, ServerNotification n) {
    if (!_go(app, api, n)) return false;
    final items = itemsFor(api);
    if (items != null)
      _keep(api, [
        for (final i in items) i.id == n.id ? i.copyWith(read: true) : i,
      ], _total);
    unawaited(api.markNotificationRead(n.id));
    return true;
  }

  static bool _go(BuildContext app, ApiService api, ServerNotification n) {
    if (forkIsReleaseNotification(n)) {
      forkOpenWatchlistReleases(app);
      return true;
    }
    if (forkIsDockNotification(n)) return forkOpenBookDock(app);
    final link = forkNotificationLink(n);
    switch (link?.kind) {
      case null:
        return false;
      case NotificationLinkKind.book:
        showBookDetailSheet(app, link!.bookId!);
      case NotificationLinkKind.requests:
        BookRequestsScreen.open(app, openList: true);
      case NotificationLinkKind.achievements:
        forkOpenAwards(app);
      case NotificationLinkKind.importedGuides:
        unawaited(openImportedGuides(app, api));
    }
    return true;
  }

  /// Opens the notifications sheet for the signed-in account.
  static void open(BuildContext context) {
    final api = context.read<AuthProvider>().apiService;
    if (api == null || isOpen) return;
    unawaited(refresh(api));
    final feed = BookOrbitNotificationSocket.instance;
    forkShowShelfSheet<void>(context, (ctx, scrollController) => _Sheet(api: api, scrollController: scrollController))
        .then((_) async {
      // Without the socket nothing recounts what the sheet changed.
      if (feed.isConnected) return;
      final count = await api.unreadNotificationCount();
      if (count != null && !feed.isConnected) feed.unread.value = (api: api, count: count);
    });
  }
}

class _Sheet extends StatefulWidget {
  final ApiService api;
  final ScrollController scrollController;

  const _Sheet({required this.api, required this.scrollController});

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  bool _loadingMore = false;
  final _live = <StreamSubscription<ServerNotification>>[];

  List<ServerNotification>? get _items => ForkNotifications.itemsFor(widget.api);

  @override
  void initState() {
    super.initState();
    ForkNotifications._openSheets++;
    ForkNotifications.changed.addListener(_onChange);
    widget.scrollController.addListener(_maybeLoadMore);
    final feed = BookOrbitNotificationSocket.instance;
    _live
      ..add(feed.incoming.listen((n) => _arrived(n, isNew: true)))
      ..add(feed.updated.listen((n) => _arrived(n, isNew: false)));
  }

  @override
  void dispose() {
    ForkNotifications._openSheets--;
    ForkNotifications.changed.removeListener(_onChange);
    widget.scrollController.removeListener(_maybeLoadMore);
    for (final s in _live) {
      s.cancel();
    }
    super.dispose();
  }

  // As the Notifications page: a live one goes to the top, replacing its
  // old row when it happened again.
  void _arrived(ServerNotification n, {required bool isNew}) {
    final items = _items;
    if (items == null) return;
    final had = items.any((i) => i.id == n.id);
    _set([n, ...items.where((i) => i.id != n.id)], ForkNotifications._total + (isNew && !had ? 1 : 0));
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  void _set(List<ServerNotification> items, [int? total]) =>
      ForkNotifications._keep(widget.api, items, total ?? ForkNotifications._total);

  void _failed() {
    if (mounted) showOverlayToast(context, AppLocalizations.of(context)!.boNotificationsUpdateFailed, icon: Icons.error_outline_rounded);
  }

  void _maybeLoadMore() {
    final items = _items;
    final c = widget.scrollController;
    if (_loadingMore || items == null || items.length >= ForkNotifications._total) return;
    if (!c.hasClients || c.position.extentAfter > 400) return;
    _loadMore(items);
  }

  Future<void> _loadMore(List<ServerNotification> items) async {
    _loadingMore = true;
    final started = ForkNotifications._edits;
    final page = await widget.api.serverNotifications(limit: ForkNotifications._pageSize, offset: items.length);
    _loadingMore = false;
    // A change made meanwhile (Clear all, say) is newer than this page.
    if (page == null || !mounted || !ForkNotifications._current(widget.api, started)) return;
    final now = _items ?? const <ServerNotification>[];
    final seen = {for (final n in now) n.id};
    _set([...now, ...page.items.where((n) => !seen.contains(n.id))], page.total);
  }

  // A link opens its book, requests or Awards from the app's own navigator,
  // which outlives this sheet; one with nowhere to go is just marked read.
  void _open(ServerNotification n) {
    if (!n.read) {
      _set([for (final i in _items ?? const <ServerNotification>[]) i.id == n.id ? i.copyWith(read: true) : i]);
      unawaited(widget.api.markNotificationRead(n.id).then((ok) {
        if (ok) return;
        _set([for (final i in _items ?? const <ServerNotification>[]) i.id == n.id ? i.copyWith(read: false) : i]);
        _failed();
      }));
    }
    final leads = forkIsDockNotification(n)
        ? forkHasBookDock(context)
        : forkIsReleaseNotification(n) || forkNotificationLink(n) != null;
    if (!leads) return;
    Navigator.pop(context);
    final app = rootNavigatorKey.currentContext;
    if (app != null && app.mounted) ForkNotifications._go(app, widget.api, n);
  }

  Future<void> _dismiss(ServerNotification n) async {
    final before = _items ?? const <ServerNotification>[];
    final at = before.indexWhere((i) => i.id == n.id);
    _set([for (final i in before) if (i.id != n.id) i], (ForkNotifications._total - 1).clamp(0, 1 << 30));
    if (await widget.api.dismissNotification(n.id)) return;
    // Put back only this one, keeping changes made since.
    final now = [...?_items];
    final missing = !now.any((i) => i.id == n.id);
    if (missing) now.insert(at.clamp(0, now.length), n);
    _set(now, ForkNotifications._total + (missing ? 1 : 0));
    _failed();
  }

  Future<void> _markAllRead() async {
    final before = _items ?? const <ServerNotification>[];
    final unread = {for (final i in before) if (!i.read) i.id};
    _set([for (final i in before) i.copyWith(read: true)]);
    if (await widget.api.markAllNotificationsRead()) return;
    _set([for (final i in _items ?? const <ServerNotification>[]) unread.contains(i.id) ? i.copyWith(read: false) : i]);
    _failed();
  }

  Future<void> _clearAll() async {
    final l = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.boNotificationsClearTitle),
        content: Text(l.boNotificationsClearBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.boNotificationsClearAll),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final before = (_items ?? const <ServerNotification>[], ForkNotifications._total);
    _set(const [], 0);
    if (await widget.api.clearNotifications()) return;
    _set(before.$1, before.$2);
    _failed();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final items = _items;
    final more = items != null && items.length < ForkNotifications._total;
    Widget note(Widget child) => SizedBox(height: 160, child: Center(child: child));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ForkSheetHeader(
          icon: Icons.notifications_outlined,
          title: l.notifications,
          // As the Notifications page's own menu.
          trailing: PopupMenuButton<String>(
            icon: Icon(Icons.more_vert_rounded, color: cs.onSurfaceVariant),
            onSelected: (v) => switch (v) {
              'read' => _markAllRead(),
              'clear' => _clearAll(),
              _ => NotificationSettingsSheet.show(context),
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'read',
                enabled: items?.any((n) => !n.read) ?? false,
                child: Text(l.boNotificationsMarkAllRead),
              ),
              PopupMenuItem(value: 'clear', enabled: items?.isNotEmpty ?? false, child: Text(l.boNotificationsClearAll)),
              PopupMenuItem(value: 'settings', child: Text(l.boNotificationsSettings)),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: widget.scrollController,
            padding: EdgeInsets.fromLTRB(0, 4, 0, 16 + MediaQuery.paddingOf(context).bottom),
            itemCount: items == null || items.isEmpty ? 1 : items.length + (more ? 1 : 0),
            itemBuilder: (context, i) {
              if (items == null) {
                return note(identical(ForkNotifications._failedFor, widget.api)
                    ? Text("Couldn't load notifications", style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant))
                    : const CircularProgressIndicator(strokeWidth: 2));
              }
              if (items.isEmpty) {
                return note(Text('No notifications', style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)));
              }
              if (i == items.length) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                );
              }
              final n = items[i];
              return Dismissible(
                key: ValueKey(n.id),
                onDismissed: (_) => _dismiss(n),
                child: forkCardContent(
                  context,
                  _Row(notification: n, onTap: () => _open(n)),
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final ServerNotification notification;
  final VoidCallback onTap;

  const _Row({required this.notification, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final n = notification;
    final color = switch (n.severity) {
      NotificationSeverity.success => cs.primary,
      NotificationSeverity.warning => Colors.amber.shade700,
      NotificationSeverity.error => cs.error,
    };
    final when = notificationTimeAgo(l, n.when, Localizations.localeOf(context).toString());
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(forkNotificationIconData(n), size: 20, color: n.read ? cs.onSurfaceVariant : color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(
                      fontWeight: n.read ? FontWeight.w400 : FontWeight.w700,
                      color: n.read ? cs.onSurfaceVariant : cs.onSurface,
                    ),
                  ),
                  Text(
                    [if (n.message != null) n.message!, if (when.isNotEmpty) when].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (!n.read)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 6),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
