import 'dart:convert';

import 'package:absorb/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  BookOrbitApiService api(MockClientHandler handler) => BookOrbitApiService(
    baseUrl: 'https://bookorbit.test',
    token: 'test-token',
    httpClient: MockClient(handler),
  );

  test('uses the listing query without pagination', () async {
    final requests = <http.Request>[];
    final client = api((request) async {
      requests.add(request);
      return http.Response('{"total":1,"kind":"temporal","buckets":[]}', 200);
    });
    final genre = base64Encode(utf8.encode('Science fiction'));
    final response = await client.forkJumpBuckets(
      '7',
      sort: 'updatedAt',
      desc: 1,
      filter: 'genres.$genre',
      collapseSeries: true,
    );
    expect(response?['total'], 1);
    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/libraries/7/books/jump-buckets');
    expect(jsonDecode(request.body), {
      'filter': {
        'type': 'group',
        'join': 'AND',
        'rules': [
          {
            'type': 'rule',
            'field': 'genre',
            'operator': 'includesAny',
            'value': ['Science fiction'],
          },
        ],
      },
      'sort': [
        {'field': 'updatedAt', 'dir': 'desc'},
        {'field': 'title', 'dir': 'asc'},
      ],
      'collapseSeries': true,
      'maxBuckets': 64,
    });
  });

  test('narrows a date sort to recent years, where BookOrbit can', () async {
    final bodies = <Map<String, dynamic>>[];
    final client = api((request) async {
      bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response('{"total":1}', 200);
    });
    await client.forkJumpBuckets('7', sort: 'addedAt', desc: 1, fromYear: 2022);
    expect((bodies.single['filter'] as Map)['rules'], [
      {
        'type': 'rule',
        'field': 'addedAt',
        'operator': 'after',
        'value': '2021-12-30',
      },
    ]);
    bodies.clear();
    await client.forkJumpBuckets('7', sort: 'addedAt', period: '2026-12');
    expect((bodies.single['filter'] as Map)['rules'], [
      {
        'type': 'rule',
        'field': 'addedAt',
        'operator': 'between',
        'value': '2026-11-30',
        'valueTo': '2027-01-02',
      },
    ]);
    expect(
      await client.forkJumpBuckets('7', sort: 'updatedAt', fromYear: 2022),
      isNull,
    );
    expect(
      await client.forkJumpBuckets(
        '7',
        sort: 'progress.finishedAt',
        collapseSeries: true,
        fromYear: 2022,
      ),
      isNull,
    );
    expect(bodies, hasLength(1));
  });

  test('rejects sorts and filters without matching server buckets', () async {
    var requests = 0;
    final client = api((_) async {
      requests++;
      return http.Response('{}', 400);
    });
    for (final sort in [
      'media.duration',
      'size',
      'sequence',
      'random',
      'mtimeMs',
    ]) {
      expect(await client.forkJumpBuckets('7', sort: sort), isNull);
    }
    for (final filter in ['narrators.TmFtZQ==', 'series.Nw==', 'unsupported']) {
      expect(await client.forkJumpBuckets('7', filter: filter), isNull);
    }
    expect(requests, 0);
  });

  test('ignores 404, network failures and invalid response types', () async {
    expect(
      await api((_) async => http.Response('{}', 404)).forkJumpBuckets('7'),
      isNull,
    );
    expect(
      await api(
        (_) async => throw http.ClientException('offline'),
      ).forkJumpBuckets('7'),
      isNull,
    );
    expect(
      await api((_) async => http.Response('[]', 200)).forkJumpBuckets('7'),
      isNull,
    );
  });
}
