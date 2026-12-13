// Fork-owned: what the reader's "You have finished" page offers next. Plain
// Dart, so the choice is unit-tested. See FORK_NOTES.md.

/// Where a book sits in a series.
/// [run] tells apart numbers that start again: volumes and chapters, or a
/// second run of the series.
typedef ForkSeriesPlace = ({
  String id,
  String name,
  String? number,
  String run,
});

Map<String, dynamic> _metadata(Map<String, dynamic> book) {
  final media = book['media'];
  final metadata = media is Map ? media['metadata'] : null;
  return metadata is Map ? metadata.cast<String, dynamic>() : const {};
}

String forkBookTitle(Map<String, dynamic> book) =>
    '${_metadata(book)['title'] ?? ''}';

String forkBookAuthor(Map<String, dynamic> book) =>
    '${_metadata(book)['authorName'] ?? ''}';

/// Every series [book] is in that has an id, in the order the server gives.
List<ForkSeriesPlace> forkSeriesPlaces(Map<String, dynamic> book) {
  final raw = _metadata(book)['series'];
  return [
    for (final s in raw is List ? raw : [raw])
      if (s is Map && s['id'] != null)
        (
          id: '${s['id']}',
          name: '${s['name'] ?? ''}',
          number: _number(s['sequence']),
          run: '${s['unit'] ?? ''}|${s['run'] ?? ''}',
        ),
  ];
}

String? _number(Object? raw) {
  final text = '${raw ?? ''}'.trim();
  if (text.isEmpty) return null;
  final value = double.tryParse(text);
  if (value == null) return text;
  return value == value.roundToDouble() ? '${value.toInt()}' : '$value';
}

/// [book]'s number in series [seriesId]. Null when it has none there.
String? forkNumberIn(Map<String, dynamic> book, String seriesId) {
  for (final place in forkSeriesPlaces(book)) {
    if (place.id == seriesId) return place.number;
  }
  return _number(book['sequence']);
}

String _runIn(Map<String, dynamic> book, String seriesId) {
  for (final place in forkSeriesPlaces(book)) {
    if (place.id == seriesId) return place.run;
  }
  return '|';
}

/// The numbers a book covers: "2" is 2 to 2, an omnibus "1-3" is 1 to 3.
(double, double)? _covers(String? number) {
  final parts = (number ?? '').split(RegExp('[-\u2013]'));
  final from = double.tryParse(parts.first.trim());
  final to = double.tryParse(parts.last.trim());
  if (parts.length > 2 || from == null || to == null || to < from) return null;
  return (from, to);
}

final _leading = RegExp(r'^\d+(\.\d+)?');

double? _sortNumber(Map<String, dynamic> book, String seriesId) {
  final match = _leading.firstMatch(forkNumberIn(book, seriesId) ?? '');
  return match == null ? null : double.tryParse(match.group(0)!);
}

/// Puts [books] in reading order by their number in the series, those with
/// none last, keeping the server's order between equals.
List<Map<String, dynamic>> forkBySeriesNumber(
  List<Map<String, dynamic>> books,
  String seriesId,
) {
  final keyed =
      [
        for (final (i, book) in books.indexed)
          (
            book: book,
            at: i,
            number: _sortNumber(book, seriesId) ?? double.infinity,
          ),
      ]..sort((a, b) {
        final byNumber = a.number.compareTo(b.number);
        return byNumber != 0 ? byNumber : a.at.compareTo(b.at);
      });
  return [for (final k in keyed) k.book];
}

/// The book to read after [currentId] in [ordered], a series in reading
/// order. A finished book is passed over, and so is another copy of the
/// book just read (the same number), an omnibus it is part of, and the books
/// inside an omnibus just read. Where the next number has several
/// copies, one the reader can open wins.
Map<String, dynamic>? forkNextInSeries(
  List<Map<String, dynamic>> ordered, {
  required String currentId,
  required String seriesId,
  required bool Function(Map<String, dynamic> book) finished,
  required bool Function(Map<String, dynamic> book) readable,
}) {
  final at = ordered.indexWhere((b) => '${b['id']}' == currentId);
  if (at < 0) return null;
  (String, String)? spot(Map<String, dynamic> b) {
    final number = forkNumberIn(b, seriesId);
    return number == null ? null : (_runIn(b, seriesId), number);
  }

  final here = spot(ordered[at]);
  final read = _covers(here?.$2);
  bool already(Map<String, dynamic> b) {
    final there = _covers(forkNumberIn(b, seriesId));
    return read != null &&
        there != null &&
        here!.$1 == _runIn(b, seriesId) &&
        there.$1 <= read.$2;
  }

  // A finished copy means that number is read, whichever copy it was.
  final done = {
    for (final b in ordered)
      if (finished(b)) ?spot(b),
    ?here,
  };
  final ahead = [
    for (final b in ordered.skip(at + 1))
      if (!finished(b) && !done.contains(spot(b)) && !already(b)) b,
  ];
  if (ahead.isEmpty) return null;
  final number = spot(ahead.first);
  if (number == null) return ahead.first;
  final copies = ahead.where((b) => spot(b) == number);
  return copies.where(readable).firstOrNull ?? copies.first;
}

/// Up to [count] books from the Discover shelf to read next: ones the reader
/// can open, not finished, and not the book just read.
List<Map<String, dynamic>> forkDiscoverPicks(
  List<dynamic>? shelves, {
  required String currentId,
  required bool Function(Map<String, dynamic> book) finished,
  required bool Function(Map<String, dynamic> book) readable,
  int count = 3,
}) {
  final seen = {currentId};
  return [
    for (final shelf in shelves ?? const [])
      if (shelf is Map &&
          shelf['id'] == 'discover' &&
          shelf['entities'] is List)
        for (final book in shelf['entities'] as List)
          if (book is Map<String, dynamic> &&
              book['id'] != null &&
              seen.add('${book['id']}') &&
              readable(book) &&
              !finished(book))
            book,
  ].take(count).toList();
}
