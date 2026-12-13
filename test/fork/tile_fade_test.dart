import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:absorb/l10n/app_localizations.dart';
import 'package:absorb/providers/auth_provider.dart';
import 'package:absorb/providers/library_provider.dart';
import 'package:absorb/services/server_backend.dart';
import 'package:absorb/widgets/library_grid_tiles.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:file/local.dart';

/// Hands every cover the same picture once [come] completes.
class _Covers implements BaseCacheManager {
  _Covers(this.file);
  final String file;
  final come = Completer<void>();

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) async* {
    await come.future;
    yield FileInfo(
      const LocalFileSystem().file(file),
      FileSource.Online,
      DateTime(2100),
      url,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends LibraryProvider {
  @override
  String? getCoverUrl(String? itemId, {int width = 400, double? coverRatio}) =>
      'https://covers.test/$itemId';
}

void main() {
  late _Covers covers;
  late Directory dir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ServerBackend.active = ServerBackend.bookorbit;
    imageCache.clear();
    imageCache.clearLiveImages();
    dir = Directory.systemTemp.createTempSync('tile_fade');
    covers = _Covers('${dir.path}/cover.png');
    CachedNetworkImageProvider.defaultCacheManager = covers;
  });
  tearDown(() {
    ServerBackend.active = ServerBackend.audiobookshelf;
    dir.deleteSync(recursive: true);
  });

  for (final ratio in [1.0, 2 / 3]) {
    testWidgets('a Library tile fades its cover in, ratio $ratio', (
      tester,
    ) async {
      final library = _Library();
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.red, BlendMode.src);
        final image = await recorder.endRecording().toImage(40, 60);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(covers.file).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
      Widget app() => MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthProvider()),
          ChangeNotifierProvider<LibraryProvider>.value(value: library),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Center(
            child: SizedBox(
              width: 120,
              height: 260,
              child: GridBookTile(
                coverAspectRatio: ratio,
                item: const {
                  'id': '7',
                  'media': {
                    'metadata': {'title': 'Title', 'authorName': 'Author'},
                  },
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app());
      await tester.pump();
      expect(find.byType(RawImage), findsNothing);
      covers.come.complete();
      for (var i = 0; i < 40 && find.byType(RawImage).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      double opacity() => tester
          .widgetList<RawImage>(find.byType(RawImage))
          .last
          .opacity!
          .value;
      final seen = <double>[opacity()];
      for (var i = 0; i < 12; i++) {
        // Other tiles' progress and covers rebuild this one meanwhile.
        library.registerUpdatedAt('8', i + 1);
        await tester.pumpWidget(app());
        await tester.pump(const Duration(milliseconds: 50));
        seen.add(opacity());
      }
      debugPrint('opacity: ${seen.map((v) => v.toStringAsFixed(2)).join(' ')}');
      expect(seen.first, 0);
      expect(seen[5], inExclusiveRange(0.2, 0.8));
      expect(seen.last, 1);
    });
  }
}
