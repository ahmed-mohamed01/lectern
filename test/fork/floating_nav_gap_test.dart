import 'package:absorb/widgets/expressive_floating_nav.dart';
import 'package:absorb/widgets/fork/frosted_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The mini player's card keeps the same margin above and below, so any
  // room the nav adds over its pill makes the lower gap the bigger one.
  testWidgets('the floating nav pill starts at the top of the nav', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: ExpressiveFloatingNav(
            reveal: kAlwaysCompleteAnimation,
            selectedIndex: 0,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
              NavigationDestination(icon: Icon(Icons.book), label: 'Library'),
            ],
            onSelected: (_) {},
            onLongPress: (_) {},
          ),
        ),
      ),
    );
    expect(
      tester.getTopLeft(find.byType(ForkFrostedPill)).dy,
      tester.getTopLeft(find.byType(ExpressiveFloatingNav)).dy,
    );
  });
}
