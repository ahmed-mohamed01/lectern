import 'dart:io';

import 'package:absorb/services/fork/home_server.dart';
import 'package:flutter_test/flutter_test.dart';

// What scripts/fork/scramble_server.py gives for https://books.example.com
// with the key 1..16.
const _scrambled = 'AQIDBAUGBwgJCgsMDQ4PEG5QMhD1nunHlHtZOwW607CXeUY8E7rVt4s';

void main() {
  tearDown(() => ForkHomeServer.debugUrl = null);

  test('a build without the value has no private server', () {
    expect(ForkHomeServer.url, isNull);
    expect(ForkHomeServer.matches('https://books.example.com'), isFalse);
    expect(ForkHomeServer.matches(''), isFalse);
    expect(ForkHomeServer.hideIn('books.example.com'), 'books.example.com');
  });

  test('reads back what the release script scrambled', () {
    expect(ForkHomeServer.unscramble(_scrambled), 'https://books.example.com');
  });

  test('anything that is not a scrambled https address gives none', () {
    expect(ForkHomeServer.unscramble(''), isNull);
    expect(ForkHomeServer.unscramble('not base64!'), isNull);
    expect(ForkHomeServer.unscramble('AQID'), isNull);
    expect(ForkHomeServer.unscramble('A' * 60), isNull);
  });

  test('the script and the app agree, and the script refuses bad input', () {
    ProcessResult run(String server) => Process.runSync(
      'python3',
      ['scripts/fork/scramble_server.py'],
      environment: {'LECTERN_SERVER': server},
    );
    for (final s in ['books.example.com', ' https://books.example.com/ ']) {
      final out = (run(s).stdout as String).trim();
      expect(out, isNot(contains('example')));
      expect(ForkHomeServer.unscramble(out), 'https://books.example.com');
    }
    for (final s in [
      '',
      'http://books.example.com',
      'https://a b.com',
      'https://books.example.com/app',
    ]) {
      final r = run(s);
      expect(r.exitCode, isNot(0), reason: s);
      expect(r.stdout, isEmpty);
      if (s.isNotEmpty) expect(r.stderr, isNot(contains(s)));
    }
  });

  test('matches the server however it was written', () {
    ForkHomeServer.debugUrl = 'https://books.example.com';
    expect(ForkHomeServer.matches('https://Books.example.com/'), isTrue);
    expect(ForkHomeServer.matches('books.example.com'), isTrue);
    expect(ForkHomeServer.matches('https://other.example.com'), isFalse);
    // The card hides the scheme, so it must not stand for http.
    expect(ForkHomeServer.matches('http://books.example.com'), isFalse);
    expect(ForkHomeServer.matches(''), isFalse);
  });

  test('takes the host out of an error', () {
    ForkHomeServer.debugUrl = 'https://books.example.com';
    expect(
      ForkHomeServer.hideIn("Failed host lookup: 'Books.example.com'"),
      "Failed host lookup: '[private-server]'",
    );
    expect(
      ForkHomeServer.hideIn('No answer at https://books.example.com:8443'),
      'No answer at [private-server]',
    );
  });
}
