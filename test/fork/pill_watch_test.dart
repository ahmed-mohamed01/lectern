import 'package:absorb/widgets/fork/mini_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a pill shrunk by scrolling leaves a visible bar behind', (
    tester,
  ) async {
    final reveal = AnimationController(vsync: const TestVSync(), value: 1);
    addTearDown(reveal.dispose);
    final bar = GlobalKey();
    var gone = 0;

    // The shell's bottom bar, as player_tab.dart builds it.
    Widget shell({required bool floating}) => Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ForkPillWatch(
          floating: floating,
          onGone: () {
            gone++;
            reveal.value = 1;
          },
          child: ForkBottomLayers(
            shown: floating ? kAlwaysCompleteAnimation : reveal,
            cardShown: floating ? reveal : null,
            card: const SizedBox.shrink(),
            nav: SizedBox(key: bar, width: 400, height: 80),
          ),
        ),
      ),
    );
    double barTop() => tester.getTopLeft(find.byKey(bar)).dy;

    await tester.pumpWidget(shell(floating: true));
    final shown = barTop();
    reveal.value = 0;
    await tester.pumpWidget(shell(floating: true));
    expect(barTop(), shown, reason: 'the pill shrinks in place');
    expect(gone, 0);

    await tester.pumpWidget(shell(floating: false));
    await tester.pump();
    expect(barTop(), shown);
    expect(gone, 1);

    // Hidden by scrolling, the standard bar stays hidden.
    reveal.value = 0;
    await tester.pumpWidget(shell(floating: false));
    await tester.pump();
    expect(barTop(), greaterThan(shown));
    expect(gone, 1);

    await tester.pumpWidget(shell(floating: true));
    await tester.pump();
    expect(gone, 1);
  });
}
