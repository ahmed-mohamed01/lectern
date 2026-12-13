import 'package:absorb/services/fork/book_end_next.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> book(
  String id,
  Object? number, {
  bool epub = true,
  bool asList = false,
  int? run,
}) {
  final series = {'id': 's', 'name': 'Anne', 'sequence': number, 'run': ?run};
  return {
    'id': id,
    'media': {
      'ebookFormat': epub ? 'epub' : null,
      'metadata': {
        'title': 'Book $id',
        'series': asList
            ? [
                {'id': 'other', 'sequence': '9'},
                series,
              ]
            : series,
      },
    },
  };
}

bool epub(Map<String, dynamic> b) => (b['media'] as Map)['ebookFormat'] != null;

String? next(
  List<Map<String, dynamic>> books,
  String from, {
  Set<String> done = const {},
}) =>
    forkNextInSeries(
          forkBySeriesNumber(books, 's'),
          currentId: from,
          seriesId: 's',
          finished: (b) => done.contains(b['id']),
          readable: epub,
        )?['id']
        as String?;

void main() {
  test('the next number follows, whatever order the server sent', () {
    final books = [book('c', '10'), book('b', '2'), book('a', '1')];
    expect(next(books, 'a'), 'b');
    expect(next(books, 'b'), 'c');
  });

  test('the last book has nothing next, nor does a book not in the list', () {
    final books = [book('a', '1'), book('b', '2')];
    expect(next(books, 'b'), isNull);
    expect(next(books, 'x'), isNull);
  });

  test('another copy of the book just read is not the next book', () {
    final books = [
      book('a', '1'),
      book('a-audio', '1.0', epub: false),
      book('b', '2'),
    ];
    expect(next(books, 'a'), 'b');
    expect(
      next([book('a', '1'), book('a-audio', '1', epub: false)], 'a'),
      isNull,
    );
  });

  test('finished books are passed over, in either copy', () {
    final books = [
      book('a', '1'),
      book('b', '2'),
      book('b-audio', '2', epub: false),
      book('c', '3'),
    ];
    expect(next(books, 'a', done: {'b'}), 'c');
    expect(next(books, 'a', done: {'b-audio'}), 'c');
  });

  test('a copy the reader can open wins, else the one there is', () {
    final books = [
      book('a', '1'),
      book('b-audio', '2', epub: false),
      book('b', '2'),
    ];
    expect(next(books, 'a'), 'b');
    expect(next(books.take(2).toList(), 'a'), 'b-audio');
  });

  test('a book in several series uses its number in this one', () {
    final books = [book('a', '1', asList: true), book('b', '2', asList: true)];
    expect(next(books, 'a'), 'b');
    expect(forkNumberIn(books.first, 's'), '1');
  });

  test('numbers that start again in a second run are other books', () {
    final books = [
      book('a1', '1', run: 1),
      book('a2', '2', run: 1),
      book('b1', '1', run: 2),
      book('b2', '2', run: 2),
    ];
    String? after(String id) =>
        forkNextInSeries(
              books,
              currentId: id,
              seriesId: 's',
              finished: (b) => b['id'] == 'a1',
              readable: epub,
            )?['id']
            as String?;
    expect(after('a2'), 'b1');
    expect(after('b1'), 'b2');
  });

  test('an omnibus is not next after a book in it, nor the other way', () {
    final books = [
      book('1', '1'),
      book('omnibus', '1-3'),
      book('2', '2'),
      book('3', '3'),
      book('4', '4'),
    ];
    expect(next(books, '1'), '2');
    expect(next(books, 'omnibus'), '4');
  });

  test('half numbers and unnumbered books', () {
    final books = [
      book('x', null),
      book('b', '2'),
      book('n', '1.5'),
      book('a', '1'),
    ];
    expect(next(books, 'a'), 'n');
    expect(next(books, 'b'), 'x');
  });

  test(
    'Discover picks skip this book, finished books and ones with no ebook',
    () {
      final shelves = [
        {
          'id': 'recently-added',
          'entities': [book('r', null)],
        },
        {
          'id': 'discover',
          'entities': [
            book('me', null),
            book('audio', null, epub: false),
            book('done', null),
            book('1', null),
            book('1', null),
            book('2', null),
            book('3', null),
            book('4', null),
          ],
        },
      ];
      final picks = forkDiscoverPicks(
        shelves,
        currentId: 'me',
        finished: (b) => b['id'] == 'done',
        readable: epub,
      );
      expect(picks.map((b) => b['id']), ['1', '2', '3']);
      expect(
        forkDiscoverPicks(
          null,
          currentId: 'me',
          finished: (_) => false,
          readable: epub,
        ),
        isEmpty,
      );
    },
  );
}
