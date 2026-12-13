// Fork-owned: the pictures on BookOrbit's phone notifications: the book's
// cover, or for one not about a book, its icon as the app's list shows it. The
// check (phone_notification_check.dart) saves one per notification as a small
// square file, so a request's button, whose isolate has no account, can show it
// again. See FORK_NOTES.md.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../screens/achievements_screen.dart'
    show achievementIcon, achievementRarityColor;
import '../../screens/server_notifications_screen.dart'
    show notificationCategoryIcon;
import '../achievements.dart';
import '../api_service.dart';
import '../server_notifications.dart';
import 'notification_rules.dart';
import 'watchlist_view_prefs.dart';

/// The picture's side, in pixels: 48 dp, as Android shows it, on the densest
/// screens.
const _side = 192;

/// The check waits no longer than this for all the pictures.
const _patience = Duration(seconds: 15);

/// One notification waits no longer than this for its cover, a few reads in
/// all, then gets its icon, well within [_patience].
const _coverPatience = Duration(seconds: 10);

Future<Directory> _folder() async =>
    Directory('${(await getTemporaryDirectory()).path}/notification_covers');

Future<File> _file(int phoneId) async =>
    File('${(await _folder()).path}/$phoneId.png');

/// Saves a picture for each of [shown]: the cover of the book it is about, or
/// its icon when it isn't about one or the cover can't be had in time.
Future<void> forkSaveNotificationCovers(
  ApiService api,
  List<ServerNotification> shown,
) async {
  if (api is! BookOrbitApiService) return;
  try {
    await Future(() async {
      await (await _folder()).create(recursive: true);
      var releases = const <String, Map<String, dynamic>>{};
      if (shown.any(forkIsReleaseNotification)) {
        // Which format's cover, as chosen for the Watchlist.
        await WatchlistViewPrefs.load();
        releases = await api.forkReleasedWorks().catchError((Object e) {
          debugPrint('[ForkNotif] watched releases not read: $e');
          return const <String, Map<String, dynamic>>{};
        });
      }
      await Future.wait([
        for (final n in shown) _save(api, n, releases[forkReleaseWorkId(n)]),
      ]);
    }).timeout(_patience);
  } catch (e) {
    debugPrint('[ForkNotif] covers not saved: $e');
  }
}

Future<void> _save(
  BookOrbitApiService api,
  ServerNotification n,
  Map<String, dynamic>? work,
) async {
  try {
    final bytes = await forkNotificationCoverBytes(
      api,
      n,
      work,
    ).timeout(_coverPatience, onTimeout: () => null);
    final square =
        (bytes == null
            ? null
            : await forkSquareCover(bytes, badge: forkProblemColor(n))) ??
        await forkIconPicture(forkNotificationIcon(n));
    if (square == null) return;
    // Whole or not at all: a button may read it at any time.
    final file = await _file(forkPhoneNotificationId(n.id));
    final part = File('${file.path}.part');
    await part.writeAsBytes(square, flush: true);
    await part.rename(file.path);
  } catch (e) {
    debugPrint('[ForkNotif] cover for ${n.id} not saved: $e');
  }
}

/// The first of [n]'s covers BookOrbit has. A request's needs the request.
Future<Uint8List?> forkNotificationCoverBytes(
  BookOrbitApiService api,
  ServerNotification n,
  Map<String, dynamic>? work,
) async {
  Future<Uint8List?> first(Iterable<String> paths) async {
    for (final path in paths) {
      try {
        if (await api.forkCoverBytes(path) case final bytes?) return bytes;
      } catch (e) {
        debugPrint('[ForkNotif] cover of ${n.id} not read: $e');
      }
    }
    return null;
  }

  if (await first([?forkNotificationCoverPath(n, work)]) case final bytes?) {
    return bytes;
  }
  final request = forkNotificationRequestId(n);
  if (request == null) return null;
  try {
    return await first(
      forkRequestCoverPaths(await api.forkBookRequest(request)),
    );
  } catch (e) {
    debugPrint('[ForkNotif] request $request not read: $e');
    return null;
  }
}

/// The cover saved for the phone notification [phoneId], if any.
Future<String?> forkNotificationCover(int phoneId) async {
  try {
    final file = await _file(phoneId);
    return await file.exists() ? file.path : null;
  } catch (_) {
    return null;
  }
}

/// Drops the covers of the notifications no longer [showing].
Future<void> forkDropNotificationCovers(Set<int> showing) async {
  try {
    final folder = await _folder();
    if (!await folder.exists()) return;
    await for (final f in folder.list()) {
      final id = int.tryParse(f.uri.pathSegments.last.split('.').first);
      if (!showing.contains(id)) await f.delete();
    }
  } catch (e) {
    debugPrint('[ForkNotif] old covers not dropped: $e');
  }
}

/// The icon for [n], in the app's list and on the phone: an achievement's
/// own, else its category's, with one of its own for the categories upstream's
/// list has none for.
IconData forkNotificationIconData(ServerNotification n) {
  final name = n.meta['iconName'];
  return switch (n.category) {
    'achievements' when name is String && name.isNotEmpty => achievementIcon(
      name,
    ),
    'monitored' => Icons.new_releases_rounded,
    'webSerials' => Icons.rss_feed_rounded,
    final category => notificationCategoryIcon(category),
  };
}

/// The colour that marks [n] as a problem, or null when it went well. The
/// app's colours follow its theme, which a background check can't read, so
/// these are fixed.
Color? forkProblemColor(ServerNotification n) => switch (n.severity) {
  NotificationSeverity.success => null,
  NotificationSeverity.warning => const Color(0xFFFFA000),
  NotificationSeverity.error => const Color(0xFFD32F2F),
};

/// The icon for [n] when it has no cover, and its colour: an achievement's
/// rarity's, else one for how it went, as in the app's list.
(IconData, Color) forkNotificationIcon(ServerNotification n) => (
  forkNotificationIconData(n),
  n.category == 'achievements'
      ? achievementRarityColor(
          AchievementRarity.values.asNameMap()[n.meta['rarity']] ??
              AchievementRarity.common,
        )
      : forkProblemColor(n) ?? const Color(0xFF4A62A8),
);

/// [icon] in its colour on a rounded square of a light tint of it, as the
/// app's notification list draws them. Null if it can't be drawn.
Future<Uint8List?> forkIconPicture((IconData, Color) icon) {
  final (glyph, color) = icon;
  return _png((canvas) {
    canvas.drawRRect(
      RRect.fromLTRBR(
        0,
        0,
        _side.toDouble(),
        _side.toDouble(),
        const Radius.circular(_side * 10 / 36),
      ),
      Paint()..color = color.withValues(alpha: 0.16),
    );
    _drawGlyph(
      canvas,
      glyph,
      color,
      size: _side * 19 / 36,
      centre: const Offset(_side / 2, _side / 2),
    );
  });
}

/// A round mark in [color] with an exclamation, in the bottom right corner.
void _drawBadge(Canvas canvas, Color color) {
  const r = _side * 0.2;
  const centre = Offset(_side - r - 4, _side - r - 4);
  canvas
    ..drawCircle(centre, r + 6, Paint()..color = const Color(0xFFFFFFFF))
    ..drawCircle(centre, r, Paint()..color = color);
  _drawGlyph(
    canvas,
    Icons.priority_high_rounded,
    const Color(0xFFFFFFFF),
    size: r * 1.5,
    centre: centre,
  );
}

void _drawGlyph(
  Canvas canvas,
  IconData glyph,
  Color color, {
  required double size,
  required Offset centre,
}) {
  final text = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(glyph.codePoint),
      style: TextStyle(
        fontFamily: glyph.fontFamily,
        package: glyph.fontPackage,
        fontSize: size,
        height: 1,
        color: color,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  text.paint(canvas, centre - Offset(text.width / 2, text.height / 2));
  text.dispose();
}

/// What [draw] paints on a square, as PNG.
Future<Uint8List?> _png(void Function(Canvas canvas) draw) async {
  ui.Image? square;
  try {
    final recorder = ui.PictureRecorder();
    draw(Canvas(recorder));
    final picture = recorder.endRecording();
    square = await picture.toImage(_side, _side);
    picture.dispose();
    final png = await square.toByteData(format: ui.ImageByteFormat.png);
    return png?.buffer.asUint8List();
  } catch (e) {
    debugPrint('[ForkNotif] picture not drawn: $e');
    return null;
  } finally {
    square?.dispose();
  }
}

/// [bytes] fitted into a square, see-through around a book's taller cover,
/// which Android would otherwise crop, with a mark in the [badge] colour in
/// its corner for a problem, so it doesn't look like the same book's good
/// news. Null when it isn't a picture.
Future<Uint8List?> forkSquareCover(Uint8List bytes, {Color? badge}) async {
  ui.Image? cover;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) => w > h
          ? ui.TargetImageSize(width: _side)
          : ui.TargetImageSize(height: _side),
    );
    final image = cover = (await codec.getNextFrame()).image;
    codec.dispose();
    return await _png((canvas) {
      canvas.drawImage(
        image,
        Offset((_side - image.width) / 2, (_side - image.height) / 2),
        Paint(),
      );
      if (badge != null) _drawBadge(canvas, badge);
    });
  } catch (e) {
    debugPrint('[ForkNotif] cover not read: $e');
    return null;
  } finally {
    cover?.dispose();
  }
}
