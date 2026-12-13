import 'dart:async';

import 'package:flutter/material.dart';

/// Keeps a screen's spacing for the system bars while a reader covers it.
///
/// The readers hide the bars, which takes their room from every screen, the
/// ones behind included, and gives it back only once the book has closed:
/// the player's buttons shifted up just as the book left. Bringing the bars
/// back as the close starts avoided the jump but stalled the close's first
/// frames, so the screens behind keep the room instead. They then have
/// nothing to lay out again, on the way in or out.
class ForkHeldInsets extends StatefulWidget {
  const ForkHeldInsets({super.key, required this.child});

  final Widget child;

  /// How long after a reader has gone its bars are waited for.
  static const grace = Duration(seconds: 1);

  static final _released = _Released();
  static int _readers = 0;
  static Timer? _graceTimer;

  static bool get _holding => _readers > 0 || _graceTimer != null;

  /// A reader is opening, its bars still showing.
  static void readerOpened() {
    _readers++;
    _graceTimer?.cancel();
    _graceTimer = null;
  }

  /// A reader has gone, its bars on their way back.
  static void readerClosed() {
    if (_readers > 0) _readers--;
    if (_readers > 0) return;
    _graceTimer?.cancel();
    _graceTimer = Timer(grace, () {
      _graceTimer = null;
      _released.fire();
    });
  }

  @override
  State<ForkHeldInsets> createState() => _ForkHeldInsetsState();
}

class _Released extends ChangeNotifier {
  void fire() => notifyListeners();
}

class _ForkHeldInsetsState extends State<ForkHeldInsets> {
  /// The spacing last seen with no reader in the way.
  MediaQueryData? _settled;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ForkHeldInsets._released,
    child: widget.child,
    builder: (context, child) {
      final live = MediaQuery.of(context);
      // Never noted while a reader hides the bars: that spacing would then
      // be held past their return.
      if (!ForkHeldInsets._holding) _settled = live;
      final settled = _settled;
      // A rotated or resized screen has new spacing, so the old is no use
      // until it is turned back.
      final hold =
          ForkHeldInsets._holding &&
          settled != null &&
          settled.size == live.size;
      return MediaQuery(
        data: hold
            ? live.copyWith(
                padding: settled.padding,
                viewPadding: settled.viewPadding,
                systemGestureInsets: settled.systemGestureInsets,
              )
            : live,
        child: child!,
      );
    },
  );
}

/// On a reader's route: the screens behind hold their spacing from before
/// the book hides the bars until they are back.
mixin ForkHoldsInsetsBehind<T> on ModalRoute<T> {
  bool _told = false;

  @override
  void install() {
    super.install();
    _told = true;
    ForkHeldInsets.readerOpened();
  }

  @override
  void dispose() {
    if (_told) ForkHeldInsets.readerClosed();
    super.dispose();
  }
}
