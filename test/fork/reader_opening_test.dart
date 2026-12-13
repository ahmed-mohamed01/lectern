import 'dart:async';

import 'package:absorb/services/player_settings.dart';
import 'package:absorb/widgets/expressive.dart';
import 'package:absorb/widgets/fork/reader_opening.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A cover that arrives when the test says so.
class _Cover extends ImageProvider<_Cover> {
  final image = Completer<ImageInfo>();
  @override
  Future<_Cover> obtainKey(ImageConfiguration configuration) async => this;
  @override
  ImageStreamCompleter loadImage(_Cover key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(image.future);

  Future<void> arrive(WidgetTester tester, int width, int height) async {
    final picture = await tester.runAsync(
      () => createTestImage(width: width, height: height),
    );
    image.complete(ImageInfo(image: picture!));
    await tester.pump();
    await tester.pump();
  }
}

void main() {
  late BuildContext page;

  Widget open({VoidCallback? onBuild}) => MaterialApp(
    home: ForkOpeningScreen(
      title: 'Aces',
      child: Builder(
        builder: (context) {
          page = context;
          onBuild?.call();
          return const Text('page');
        },
      ),
    ),
  );

  double opacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.ancestor(
          of: find.text('Aces'),
          matching: find.byType(AnimatedOpacity),
        ),
      )
      .opacity;

  testWidgets('the title and spinner stay until the page is ready', (
    tester,
  ) async {
    await tester.pumpWidget(open());
    // The page is built underneath at once, so it can load.
    expect(find.text('page'), findsOneWidget);
    expect(find.byType(AdaptiveSpinner), findsOneWidget);
    // A slow download is waited for, however long it takes.
    await tester.pump(const Duration(seconds: 30));
    expect(opacity(tester), 1);

    ForkOpeningScreen.done(page);
    await tester.pump();
    expect(opacity(tester), 0);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byType(AdaptiveSpinner), findsNothing);
    expect(find.text('page'), findsOneWidget);
  });

  testWidgets('a built page that never settles is shown after the cap', (
    tester,
  ) async {
    await tester.pumpWidget(open());
    ForkOpeningScreen.pageBuilt(page);
    await tester.pump(const Duration(milliseconds: 2900));
    expect(opacity(tester), 1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(opacity(tester), 0);
  });

  testWidgets('an error found while building shows at once', (tester) async {
    await tester.pumpWidget(open(onBuild: () {}));
    await tester.pumpWidget(open(onBuild: () => ForkOpeningScreen.done(page)));
    await tester.pump();
    expect(opacity(tester), 0);
    expect(tester.takeException(), isNull);
  });

  group('the cover beside the title', () {
    Widget covered(_Cover cover) => MaterialApp(
      home: ForkOpeningScreen(
        title: 'Aces',
        cover: cover,
        child: const Text('page'),
      ),
    );

    for (final (shape, width, ratio) in [
      ('square', 60, 1.0),
      ('portrait', 40, 2 / 3),
    ]) {
      testWidgets('comes up with it, $shape', (tester) async {
        final cover = _Cover();
        await tester.pumpWidget(covered(cover));
        await tester.pump(const Duration(milliseconds: 30));
        expect(find.text('Aces'), findsNothing);
        await cover.arrive(tester, width, 60);
        final box = tester.getSize(find.byType(RawImage));
        expect(box.width / box.height, closeTo(ratio, 0.01));
        expect(
          tester.getRect(find.text('Aces')).left,
          greaterThan(tester.getRect(find.byType(RawImage)).right),
        );
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('is left out when it comes late', (tester) async {
      final cover = _Cover();
      await tester.pumpWidget(covered(cover));
      await tester.pump(const Duration(milliseconds: 160));
      final title = tester.getRect(find.text('Aces'));
      await cover.arrive(tester, 60, 60);
      expect(find.byType(RawImage), findsNothing);
      expect(tester.getRect(find.text('Aces')), title);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('on e-ink it goes at once, without a fade', (tester) async {
    PlayerSettings.einkMode = true;
    addTearDown(() => PlayerSettings.einkMode = false);
    await tester.pumpWidget(open());
    ForkOpeningScreen.done(page);
    await tester.pump();
    expect(find.byType(AdaptiveSpinner), findsNothing);
    expect(find.text('page'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the system bars hiding under it move nothing', (tester) async {
    const bars = FakeViewPadding(top: 72, bottom: 96);
    tester.view.padding = bars;
    tester.view.viewPadding = bars;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(open());
    final title = tester.getRect(find.text('Aces'));
    final spinner = tester.getRect(find.byType(AdaptiveSpinner));
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
    await tester.pump();
    expect(tester.getRect(find.text('Aces')), title);
    expect(tester.getRect(find.byType(AdaptiveSpinner)), spinner);
  });
}
