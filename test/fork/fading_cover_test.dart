import 'dart:async';
import 'dart:ui' as ui;

import 'package:absorb/services/fork/cover_sight.dart';
import 'package:absorb/services/player_settings.dart';
import 'package:absorb/services/server_backend.dart';
import 'package:absorb/widgets/fork/fading_cover.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// A cover whose picture arrives when the test says.
class _Cover extends ImageProvider<_Cover> {
  final _done = Completer<ImageInfo>();

  Future<void> arrive(WidgetTester tester) async {
    final image = await tester.runAsync(() {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.red, BlendMode.src);
      return recorder.endRecording().toImage(4, 4);
    });
    _done.complete(ImageInfo(image: image!));
    await tester.pump();
    await tester.pump();
  }

  void fail() => _done.completeError('gone');

  @override
  Future<_Cover> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Cover key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_done.future);
}

const _placeholder = Key('placeholder');
const _error = Key('error');

Widget _app(Widget child, {bool still = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Center(child: SizedBox(width: 50, height: 50, child: child)),
      ),
    );

Widget _fading(_Cover cover, {bool fade = true}) => ForkFadingCover(
      image: cover,
      fit: BoxFit.cover,
      fade: fade,
      placeholder: const SizedBox(key: _placeholder),
      error: const SizedBox(key: _error),
    );

double _opacity(WidgetTester tester) =>
    tester.renderObject<RenderImage>(find.byType(RawImage)).opacity?.value ?? 1;

void main() {
  setUp(() {
    PlayerSettings.einkMode = false;
    imageCache.clear();
    imageCache.clearLiveImages();
  });
  tearDown(() => PlayerSettings.einkMode = false);

  testWidgets('a cover that had to load fades in over its placeholder', (tester) async {
    final cover = _Cover();
    await tester.pumpWidget(_app(_fading(cover)));
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);

    await cover.arrive(tester);
    expect(_opacity(tester), lessThan(0.1));
    expect(find.byKey(_placeholder), findsOneWidget, reason: 'it shows through the fade');

    await tester.pump(const Duration(milliseconds: 250));
    expect(_opacity(tester), inExclusiveRange(0.2, 0.8));

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(_opacity(tester), 1);
    expect(find.byKey(_placeholder), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  test('only BookOrbit covers fade', () {
    addTearDown(() => ServerBackend.active = ServerBackend.audiobookshelf);
    ServerBackend.active = ServerBackend.audiobookshelf;
    expect(forkFadeCovers, isFalse);
    ServerBackend.active = ServerBackend.bookorbit;
    expect(forkFadeCovers, isTrue);
  });

  testWidgets('the fade adds no layer of its own', (tester) async {
    final cover = _Cover();
    await tester.pumpWidget(_app(_fading(cover)));
    await cover.arrive(tester);
    await tester.pump(const Duration(milliseconds: 250));
    final fading = find.byType(ForkFadingCover);
    expect(find.descendant(of: fading, matching: find.byType(FadeTransition)), findsNothing);
    expect(find.descendant(of: fading, matching: find.byType(Opacity)), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('a cover already in memory shows at once', (tester) async {
    final cover = _Cover();
    await tester.pumpWidget(_app(_fading(cover)));
    await cover.arrive(tester);
    await tester.pumpAndSettle();
    await tester.pumpWidget(_app(const SizedBox()));

    await tester.pumpWidget(_app(_fading(cover)));
    expect(_opacity(tester), 1);
    expect(find.byKey(_placeholder), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  for (final (name, set) in [
    ('e-ink mode', () => PlayerSettings.einkMode = true),
    ('the reduced motion setting', () {}),
    ('fade off', () {}),
  ]) {
    testWidgets('$name swaps the cover in without a fade', (tester) async {
      set();
      final cover = _Cover();
      await tester.pumpWidget(_app(
        _fading(cover, fade: name != 'fade off'),
        still: name == 'the reduced motion setting',
      ));
      await cover.arrive(tester);
      expect(_opacity(tester), 1);
      expect(find.byKey(_placeholder), findsNothing);
    });
  }

  testWidgets('a cover that arrives on a hidden tab is whole when the tab opens', (tester) async {
    final cover = _Cover();
    Widget tab(bool on) => _app(TickerMode(enabled: on, child: _fading(cover)));
    await tester.pumpWidget(tab(false));
    await cover.arrive(tester);
    await tester.pumpWidget(tab(true));
    expect(_opacity(tester), 1);
  });

  testWidgets('a fade cut short by leaving the tab is over on the way back', (tester) async {
    final cover = _Cover();
    Widget tab(bool on) => _app(TickerMode(enabled: on, child: _fading(cover)));
    await tester.pumpWidget(tab(true));
    await cover.arrive(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester), lessThan(0.5), reason: 'still fading when the tab is left');

    await tester.pumpWidget(tab(false));
    await tester.pumpWidget(tab(true));
    expect(_opacity(tester), 1);
    expect(find.byKey(_placeholder), findsNothing);
  });

  testWidgets('a new cover on the same tile fades in again', (tester) async {
    final first = _Cover(), second = _Cover();
    await tester.pumpWidget(_app(_fading(first)));
    await first.arrive(tester);
    await tester.pumpAndSettle();
    await tester.pumpWidget(_app(_fading(second)));
    expect(find.byKey(_placeholder), findsOneWidget);
    await second.arrive(tester);
    expect(_opacity(tester), lessThan(0.1));
    await tester.pumpAndSettle();
  });

  testWidgets('a cover that fails shows the error tile', (tester) async {
    final cover = _Cover();
    await tester.pumpWidget(_app(_fading(cover)));
    cover.fail();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(_error), findsOneWidget);
  });

  group('CoverSight', () {
    Widget waiting(String url, _Cover cover) => SizedBox(
          width: 100,
          height: 300,
          child: ForkFadingCover(
            image: cover,
            url: url,
            fit: BoxFit.cover,
            error: const SizedBox(),
          ),
        );

    testWidgets('picks on-screen covers from the top left, then the nearest', (tester) async {
      final covers = {for (final u in ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']) u: _Cover()};
      final urls = covers.keys.toList();
      // Two a row, 300 high, on a 600 high screen: a to d are on screen.
      await tester.pumpWidget(MaterialApp(
        home: SingleChildScrollView(
          child: Wrap(children: [
            for (final u in urls) SizedBox(width: 400, child: waiting(u, covers[u]!)),
          ]),
        ),
      ));
      final left = urls.reversed.toList();
      final order = <String>[];
      while (left.isNotEmpty) {
        final next = CoverSight.next(left)!;
        order.add(next);
        left.remove(next);
      }
      expect(order, urls);
      expect(CoverSight.next(['elsewhere']), isNull);

      await covers['a']!.arrive(tester);
      expect(CoverSight.next(['a']), isNull, reason: 'it has its picture');
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      expect(CoverSight.next(urls), isNull, reason: 'no tile is left');
    });

    testWidgets('leaves out covers on a tab that is not showing', (tester) async {
      final hidden = _Cover(), shown = _Cover();
      Widget tabs(int index) => MaterialApp(
            home: IndexedStack(index: index, children: [
              waiting('first', hidden),
              waiting('second', shown),
            ]),
          );
      await tester.pumpWidget(tabs(1));
      expect(CoverSight.next(['first']), isNull);
      expect(CoverSight.next(['first', 'second']), 'second');
      await tester.pumpWidget(tabs(0));
      expect(CoverSight.next(['first', 'second']), 'first');
    });
  });
}
