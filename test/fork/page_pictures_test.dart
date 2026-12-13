import 'package:flutter_test/flutter_test.dart';
import 'package:absorb/widgets/fork/page_pictures.dart';

class _Picture {
  _Picture(this.name);
  final String name;
  bool freed = false;
}

void main() {
  late DateTime now;
  late ForkPagePictures<_Picture> pictures;

  setUp(() {
    now = DateTime(2026, 11, 20);
    pictures = ForkPagePictures((p) => p.freed = true, clock: () => now);
  });

  test('frees pictures nothing holds once past the grace', () {
    final dropped = _Picture('dropped');
    final kept = _Picture('kept');
    pictures.add(dropped, (_) => false);
    pictures.add(kept, (_) => false);
    now = now.add(const Duration(seconds: 3));

    pictures.add(_Picture('new'), (p) => identical(p, kept));

    expect(dropped.freed, isTrue);
    expect(kept.freed, isFalse);
    expect(pictures.length, 2);
  });

  test('a turn back through many pages keeps memory flat', () {
    // Each turn pictures a page and the reader keeps only the latest three.
    final held = <_Picture>[];
    for (var turn = 0; turn < 40; turn++) {
      now = now.add(const Duration(seconds: 2));
      final shot = _Picture('$turn');
      pictures.add(shot, held.contains);
      held.add(shot);
      if (held.length > 3) held.removeAt(0);
    }
    // The three held plus the few still inside their grace.
    expect(pictures.length, lessThanOrEqualTo(6));
  });

  test('never frees a picture inside its grace, held or not', () {
    final fresh = _Picture('fresh');
    pictures.add(fresh, (_) => false);
    now = now.add(const Duration(seconds: 1));
    pictures.add(_Picture('next'), (_) => false);
    expect(fresh.freed, isFalse);
  });

  test('closing the reader frees them all', () {
    final a = _Picture('a'), b = _Picture('b');
    pictures.add(a, (_) => true);
    pictures.add(b, (_) => true);
    pictures.freeAll();
    expect([a.freed, b.freed], [true, true]);
    expect(pictures.length, 0);
  });

  group('landing pictures', () {
    test('fit when the turn landed on another page', () {
      expect(
        forkLandingPictureFits(
          from: 'a',
          now: 'b',
          looksThen: 2,
          looksNow: 2,
          movesSince: 1,
        ),
        isTrue,
      );
    });
    test('do not fit a turn laid back down on the same page', () {
      expect(
        forkLandingPictureFits(
          from: 'a',
          now: 'a',
          looksThen: 2,
          looksNow: 2,
          movesSince: 1,
        ),
        isFalse,
      );
    });
    test('do not fit once the page looks different', () {
      expect(
        forkLandingPictureFits(
          from: 'a',
          now: 'b',
          looksThen: 2,
          looksNow: 3,
          movesSince: 1,
        ),
        isFalse,
      );
    });
    test('do not fit once the page moved again after the turn', () {
      expect(
        forkLandingPictureFits(
          from: 'a',
          now: 'c',
          looksThen: 2,
          looksNow: 2,
          movesSince: 2,
        ),
        isFalse,
      );
    });
    test('fit a turn back noted after the page moved', () {
      expect(
        forkLandingPictureFits(
          from: 'b',
          now: 'a',
          looksThen: 2,
          looksNow: 2,
          movesSince: 0,
        ),
        isTrue,
      );
    });
    test('do not fit before the page has a place', () {
      expect(
        forkLandingPictureFits(
          from: 'a',
          now: null,
          looksThen: 2,
          looksNow: 2,
          movesSince: 1,
        ),
        isFalse,
      );
    });
  });

  group('a swipe during a turn', () {
    test('waits for the turn when the page turns are drawn', () {
      expect(
        forkSwipeWaitsForTurn(curlOn: true, curling: true, selecting: false),
        isTrue,
      );
    });
    test('is not held when no turn is running', () {
      expect(
        forkSwipeWaitsForTurn(curlOn: true, curling: false, selecting: false),
        isFalse,
      );
    });
    test('is not held with turns not drawn or text selected', () {
      expect(
        forkSwipeWaitsForTurn(curlOn: false, curling: true, selecting: false),
        isFalse,
      );
      expect(
        forkSwipeWaitsForTurn(curlOn: true, curling: true, selecting: true),
        isFalse,
      );
    });
    test('gives up within a second', () {
      expect(forkSwipeTurnWait, lessThanOrEqualTo(const Duration(seconds: 1)));
    });
  });

  group('the picture a closing book shows', () {
    test('serves only the page and look it was taken of', () {
      final close = ForkClosePicture<String>()..put('a', 'cfi1', 3);
      expect(close.ready('cfi1', 3), 'a');
      expect(close.ready('cfi2', 3), isNull);
      expect(close.ready('cfi1', 4), isNull);
      expect(close.ready(null, 3), isNull);
      expect(close.wants('cfi1', 3), isFalse);
      expect(close.wants('cfi2', 3), isTrue);
      expect(close.wants(null, 3), isFalse);
    });

    test('a retake keeps the old picture until the new one is in', () {
      final close = ForkClosePicture<String>()..put('old', 'cfi1', 3);
      close.carry(null, 'cfi1', 4);
      expect(close.ready('cfi1', 4), 'old');
      expect(close.wants('cfi1', 4), isTrue);
      close.put('new', 'cfi1', 4);
      expect(close.ready('cfi1', 4), 'new');
      expect(close.wants('cfi1', 4), isFalse);
    });

    test("a retake carries over a page turn's own picture", () {
      final close = ForkClosePicture<String>()..carry('turn', 'cfi1', 4);
      expect(close.ready('cfi1', 4), 'turn');
      // Any other change of look still drops it.
      expect(close.ready('cfi1', 5), isNull);
    });

    test('a retake carries no picture of another page', () {
      final close = ForkClosePicture<String>()..put('a', 'cfi1', 3);
      close.carry(null, 'cfi2', 4);
      expect(close.ready('cfi2', 4), isNull);
    });

    test('is freed once, by the pool, and not while held', () {
      var now = DateTime(2026);
      final freed = <String>[];
      final pool = ForkPagePictures<String>(freed.add, clock: () => now);
      final close = ForkClosePicture<String>();
      bool holds(String p) => identical(p, close.image);
      pool.add('a', holds);
      close.put('a', 'cfi1', 1);
      now = now.add(const Duration(seconds: 10));
      pool.add('b', holds);
      expect(freed, isEmpty);
      close.put('b', 'cfi2', 1);
      pool.freeAll();
      expect(freed, ['a', 'b']);
    });
  });
}
