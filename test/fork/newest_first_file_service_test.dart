import 'dart:async';

import 'package:absorb/services/fork/newest_first_file_service.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server whose answers arrive when the test says.
class _Server extends FileService {
  final started = <String>[];
  final bodies = <String, StreamController<List<int>>>{};
  int status = 200;

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) async {
    started.add(url);
    final body = bodies[url] = StreamController<List<int>>();
    return _Response(body.stream, status);
  }
}

class _Response implements FileServiceResponse {
  _Response(this.content, this.statusCode);
  @override
  final Stream<List<int>> content;
  @override
  final int statusCode;
  @override
  int? get contentLength => null;
  @override
  DateTime get validTill => DateTime.now().add(const Duration(days: 1));
  @override
  String? get eTag => null;
  @override
  String get fileExtension => '.jpg';
}

void main() {
  test('the cache manager queue is bypassed', () {
    expect(NewestFirstFileService(inner: _Server()).concurrentFetches, greaterThan(10000));
  });

  test('past the limit, the newest cover asked for goes next', () async {
    final server = _Server();
    final files = NewestFirstFileService(inner: server, width: 2);
    final responses = <String, Future<FileServiceResponse>>{
      for (final u in ['a', 'b', 'c', 'd', 'e']) u: files.get(u),
    };
    await pumpEventQueue();
    expect(server.started, ['a', 'b']);
    expect(files.load, (active: 2, waiting: 3));

    // a's body arrives: e, the newest, goes next, not c.
    final a = (await responses['a']!).content.toList();
    await server.bodies['a']!.close();
    await a;
    await pumpEventQueue();
    expect(server.started, ['a', 'b', 'e']);
  });

  test('a cover on screen goes before a newer one', () async {
    final server = _Server();
    final files = NewestFirstFileService(
      inner: server,
      width: 1,
      first: (waiting) => waiting.contains('b') ? 'b' : null,
    );
    final a = files.get('a');
    for (final u in ['b', 'c', 'd']) {
      unawaited(files.get(u));
    }
    await pumpEventQueue();
    final body = (await a).content.toList();
    await server.bodies['a']!.close();
    await body;
    await pumpEventQueue();
    expect(server.started, ['a', 'b']);
  });

  test('with nothing waiting on screen, the newest goes', () async {
    final server = _Server();
    final files = NewestFirstFileService(inner: server, width: 1, first: (_) => null);
    final a = files.get('a');
    unawaited(files.get('b'));
    unawaited(files.get('c'));
    await pumpEventQueue();
    final body = (await a).content.toList();
    await server.bodies['a']!.close();
    await body;
    await pumpEventQueue();
    expect(server.started, ['a', 'c']);
  });

  test('when picking the next cover fails, the newest goes and no slot is lost', () async {
    final server = _Server();
    final files = NewestFirstFileService(inner: server, width: 1, first: (_) => throw StateError('gone'));
    final a = files.get('a');
    unawaited(files.get('b'));
    unawaited(files.get('c'));
    await pumpEventQueue();
    final body = (await a).content.toList();
    server.bodies['a']!.add([1]);
    await server.bodies['a']!.close();
    expect(await body, [[1]]);
    await pumpEventQueue();
    expect(server.started, ['a', 'c']);
    expect(files.load, (active: 1, waiting: 1));
  });

  test('a slot is held until the body has arrived, not just the headers', () async {
    final server = _Server();
    final files = NewestFirstFileService(inner: server, width: 1);
    final first = await files.get('a');
    unawaited(files.get('b'));
    await pumpEventQueue();
    expect(server.started, ['a'], reason: 'a is still downloading');
    final body = first.content.toList();
    server.bodies['a']!.add([1, 2, 3]);
    await server.bodies['a']!.close();
    expect(await body, [[1, 2, 3]]);
    await pumpEventQueue();
    expect(server.started, ['a', 'b']);
  });

  test('an answer with no body to read, or a dropped body, frees its slot', () async {
    final server = _Server()..status = 404;
    final files = NewestFirstFileService(inner: server, width: 1);
    expect((await files.get('a')).statusCode, 404);
    expect(files.load, (active: 0, waiting: 0));

    server.status = 200;
    final b = await files.get('b');
    final sub = b.content.listen((_) {});
    await pumpEventQueue();
    await sub.cancel();
    expect(files.load, (active: 0, waiting: 0));
  });

  testWidgets('a body nobody reads gives its slot back in time', (tester) async {
    final server = _Server();
    final files = NewestFirstFileService(inner: server, width: 1, holdAtMost: const Duration(seconds: 5));
    unawaited(files.get('a'));
    await tester.pump();
    expect(files.load, (active: 1, waiting: 0));
    await tester.pump(const Duration(seconds: 6));
    expect(files.load, (active: 0, waiting: 0));
  });
}
