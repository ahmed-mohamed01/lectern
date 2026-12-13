import 'dart:async';

import 'title_days.dart';

// Fork-owned: one Library listing, newest (or oldest) first, with the days that
// hold an import listed by title. Pure Dart. See FORK_NOTES.md.

/// Where the days listed by title sit in a listing of [total] rows.
class ForkTitleOrder {
  static const none = ForkTitleOrder(total: 0, days: []);

  final int total;
  final List<ForkTitleDay> days;

  const ForkTitleOrder({required this.total, required this.days});
}

/// Where a listing's rows come from. Null answers are failed requests.
abstract interface class ForkTitleSource {
  /// A page of the listing in the server's own order.
  Future<Map<String, dynamic>?> listing(int page, int limit);

  Future<ForkDayRows?> dayBooks(ForkTitleDay day, int offset, int count);

  /// Where [days] sit now that the library has changed.
  Future<ForkTitleOrder?> placeAgain(List<ForkTitleDay> days);
}

/// Rows, or why there are none: [changed] when the library no longer matches
/// the order, otherwise a failed request.
typedef _Rows = ({List<Map<String, dynamic>>? rows, bool changed});

const _Rows _failed = (rows: null, changed: false);
const _Rows _changed = (rows: null, changed: true);

/// Serves a listing's pages in one order for as long as it is open.
///
/// Going newest first partway, after a failed request or a change to the
/// library, showed some of a day's books twice and others never, because the
/// rows already shown were by title. So a failed page fails, and its retry asks
/// again. A change to the library finds where the same days sit now. Only the
/// first page, with nothing shown before it, can settle on newest first: the
/// scroller asks for page 0 again, in bigger pages, with rows on screen.
class ForkTitleListing {
  ForkTitleListing({
    this.nameOf,
    this.wait = const Duration(milliseconds: 1500),
  });

  /// A tile's title, for series collapsed: BookOrbit can't list those by
  /// title, so a day's tiles are read whole and sorted here. Null for books.
  final String Function(Map<String, dynamic> row)? nameOf;

  /// How long a page may wait for the days, and the first page in all.
  final Duration wait;

  final _from = Completer<int>();
  final _settled = Completer<void>();
  final _tiles = <String, Future<_Rows>>{};
  Future<ForkTitleOrder?>? _placing;

  ForkTitleOrder get order => _order;
  ForkTitleOrder _order = ForkTitleOrder.none;

  bool get settled => _settled.isCompleted;

  /// A page has been handed out, so the order can't be given up any more.
  bool _shown = false;

  /// The first row any of the days could reach, known before the days are.
  void from(int row) {
    if (!_from.isCompleted) _from.complete(row);
  }

  /// Sets the order, once. Later answers are too late: rows are on screen.
  void settle(ForkTitleOrder found) {
    if (settled) return;
    _order = found;
    _settled.complete();
    from(0);
  }

  Future<Map<String, dynamic>?> page(
    ForkTitleSource source, {
    required int page,
    required int limit,
  }) async {
    final answer = await _page(source, page, limit);
    if (answer != null) _shown = true;
    return answer;
  }

  Future<Map<String, dynamic>?> _page(
    ForkTitleSource source,
    int page,
    int limit,
  ) async {
    final clock = Stopwatch()..start();
    Duration left() {
      final rest = wait - clock.elapsed;
      return rest.isNegative ? Duration.zero : rest;
    }

    // Most listings don't open on an import, so the first page is asked for
    // while the days are still being worked out.
    final early = page == 0 && !_shown ? source.listing(page, limit) : null;
    Future<Map<String, dynamic>?> plain() =>
        early ?? source.listing(page, limit);

    final from = await _from.future.timeout(wait, onTimeout: () => 0);
    if ((page + 1) * limit <= from) return plain();
    await _settled.future.timeout(
      left(),
      onTimeout: () => settle(ForkTitleOrder.none),
    );
    if (_order.days.isEmpty) return plain();
    if (early == null) return _ordered(source, page, limit, plain);
    final first = await _ordered(
      source,
      page,
      limit,
      plain,
    ).timeout(left(), onTimeout: () => null);
    if (first != null || _shown) return first;
    _order = ForkTitleOrder.none;
    _tiles.clear();
    return early;
  }

  Future<Map<String, dynamic>?> _ordered(
    ForkTitleSource source,
    int page,
    int limit,
    Future<Map<String, dynamic>?> Function() plain,
  ) async {
    // Twice: once more after a change to the library.
    for (var attempt = 0; attempt < 2; attempt++) {
      final now = _order;
      if (now.days.isEmpty) return plain();
      final parts = forkPageParts(page * limit, limit, now.total, now.days);
      if (parts.isEmpty) return plain();
      final answers = await Future.wait([
        for (final part in parts)
          if (part.day case final day?)
            _dayPart(source, now, day, part)
          else if (parts.length == 1)
            plain().then((answer) => _listed(answer, now.total))
          else
            _between(source, now, part),
      ]);
      if (answers.any((a) => a.rows == null && !a.changed)) return null;
      if (answers.every((a) => a.rows != null) && identical(now, _order)) {
        return {
          'results': [for (final a in answers) ...a.rows!],
          'total': now.total,
          'limit': limit,
          'page': page,
        };
      }
      if (await placeAgain(source, now) == null) return null;
    }
    return null;
  }

  /// The order once [stale] no longer matches the library, or null when the
  /// request failed. Pages that notice together ask once.
  Future<ForkTitleOrder?> placeAgain(
    ForkTitleSource source,
    ForkTitleOrder stale,
  ) {
    if (!identical(stale, _order)) return Future.value(_order);
    return _placing ??= () async {
      try {
        final next = await source.placeAgain(stale.days);
        if (next == null) return null;
        if (identical(stale, _order)) {
          _order = next;
          _tiles.clear();
        }
        return _order;
      } finally {
        _placing = null;
      }
    }();
  }

  /// [day]'s tiles by title with series collapsed, or null if they can't be
  /// read as [order] has them. A day the order no longer holds isn't read: its
  /// old place would be kept as the new one's.
  Future<List<Map<String, dynamic>>?> tilesOf(
    ForkTitleSource source,
    ForkTitleDay day,
  ) async => _order.days.contains(day)
      ? (await _dayTiles(source, _order, day)).rows
      : null;

  Future<_Rows> _dayPart(
    ForkTitleSource source,
    ForkTitleOrder now,
    ForkTitleDay day,
    ForkPagePart part,
  ) async {
    if (nameOf != null) {
      final tiles = await _dayTiles(source, now, day);
      final rows = tiles.rows;
      if (rows == null) return tiles;
      return (
        rows: rows.skip(part.offset).take(part.count).toList(),
        changed: false,
      );
    }
    final answer = await source.dayBooks(day, part.offset, part.count);
    if (answer == null) return _failed;
    return answer.total == day.count && answer.rows.length == part.count
        ? (rows: answer.rows, changed: false)
        : _changed;
  }

  /// Read once per order; a failure is let go, so the next ask tries again.
  Future<_Rows> _dayTiles(
    ForkTitleSource source,
    ForkTitleOrder now,
    ForkTitleDay day,
  ) {
    final held = _tiles[day.key];
    if (held != null) return held;
    late final Future<_Rows> load;
    load = () async {
      const size = 200;
      final end = day.index + day.count;
      final answers = await Future.wait([
        for (var page = day.index ~/ size; page * size < end; page++)
          source.listing(page, size),
      ]);
      final read = _joined(answers, now.total, day.index % size, day.count);
      final rows = read.rows;
      if (rows == null) {
        if (identical(_tiles[day.key], load)) _tiles.remove(day.key);
        return read;
      }
      return (
        rows: [
          for (final i in forkTitleOrder(rows.map(nameOf!).toList())) rows[i],
        ],
        changed: false,
      );
    }();
    return _tiles[day.key] = load;
  }

  static Future<_Rows> _between(
    ForkTitleSource source,
    ForkTitleOrder now,
    ForkPagePart part,
  ) async {
    final ask = forkPagesFor(part.offset, part.count);
    final answers = await Future.wait([
      for (final page in ask.pages) source.listing(page, ask.size),
    ]);
    return _joined(answers, now.total, ask.skip, part.count);
  }

  static _Rows _joined(
    List<Map<String, dynamic>?> answers,
    int total,
    int skip,
    int count,
  ) {
    if (answers.contains(null)) return _failed;
    final parts = [for (final answer in answers) _listed(answer, total)];
    if (parts.any((part) => part.changed)) return _changed;
    final rows = [
      for (final part in parts) ...part.rows!,
    ].skip(skip).take(count).toList();
    return rows.length == count ? (rows: rows, changed: false) : _changed;
  }

  static _Rows _listed(Map<String, dynamic>? answer, int total) {
    if (answer == null) return _failed;
    if (answer['total'] != total) return _changed;
    final rows = answer['results'] as List<dynamic>? ?? const [];
    return (
      rows: rows.whereType<Map<String, dynamic>>().toList(),
      changed: false,
    );
  }
}
