part of '../api_service.dart';

/// The date filter that matches a date sort, or null where BookOrbit has none
/// or where it would change which book stands for a collapsed series.
String? forkJumpDateField(String? sort, {required bool collapseSeries}) =>
    switch (sort) {
      'addedAt' => 'addedAt',
      'progress.createdAt' when !collapseSeries => 'startedAt',
      'progress.finishedAt' when !collapseSeries => 'finishedAt',
      _ => null,
    };

extension ForkBookOrbitJumpBuckets on BookOrbitApiService {
  Future<Map<String, dynamic>?> forkJumpBuckets(
    String libraryId, {
    String? sort,
    int desc = 0,
    String? filter,
    bool collapseSeries = false,
    int? fromYear,
    String? period,
    ({DateTime from, DateTime to})? added,
    DateTime? addedAfter,
  }) async {
    // The listing translator falls back to title or addedAt for some app
    // sorts. Those aliases would put unrelated labels on the rail.
    const supportedSorts = {
      null,
      'media.metadata.title',
      'media.metadata.titleIgnorePrefix',
      'media.metadata.author',
      'media.metadata.authorName',
      'media.metadata.authorNameLF',
      'media.metadata.publishedYear',
      'addedAt',
      'updatedAt',
      'progress',
      'progress.createdAt',
      'progress.finishedAt',
    };
    if (!supportedSorts.contains(sort) ||
        (filter?.startsWith('narrators.') ?? false)) {
      return null;
    }
    final dateField = forkJumpDateField(sort, collapseSeries: collapseSeries);
    if ((fromYear != null || period != null) && dateField == null) return null;
    // A day either side, for the same reason as below.
    final start = period == null
        ? null
        : DateTime.tryParse(
            period.length == 4 ? '$period-01-01T00:00Z' : '$period-01T00:00Z',
          );
    if (period != null && start == null) return null;
    final from = start == null
        ? null
        : _day(start.subtract(const Duration(days: 1)));
    final to = start == null
        ? null
        : _day(
            period!.length == 4
                ? DateTime.utc(start.year + 1, 1, 2)
                : DateTime.utc(start.year, start.month + 1, 2),
          );
    try {
      final translated = await _translateFilter(filter);
      if (translated.unsupported || translated.seriesId != null) return null;
      final rules = [
        ...translated.rules,
        // A day early, so no time zone can cut into the first year; the
        // caller drops what that lets in.
        if (fromYear != null)
          _rule(dateField!, 'after', '${fromYear - 1}-12-30'),
        if (period != null) _rule(dateField!, 'between', from, to),
        if (added != null) _addedRule(added),
        if (addedAfter != null)
          _rule('addedAt', 'after', addedAfter.toIso8601String()),
      ];
      final id = Uri.encodeComponent(libraryId);
      final result = await _boPost('/libraries/$id/books/jump-buckets', {
        if (rules.isNotEmpty)
          'filter': {'type': 'group', 'join': 'AND', 'rules': rules},
        'sort': _translateSort(sort, desc == 1),
        if (collapseSeries) 'collapseSeries': true,
        if (translated.q != null) 'q': translated.q,
        'maxBuckets': 64,
      });
      return result is Map<String, dynamic> ? result : null;
    } catch (e) {
      debugPrint('[FastScroll] labels failed: $e');
      return null;
    }
  }

  static String _day(DateTime d) => d.toIso8601String().substring(0, 10);

  Map<String, dynamic> _addedRule(({DateTime from, DateTime to}) added) =>
      _rule(
        'addedAt',
        'between',
        added.from.toIso8601String(),
        added.to.toIso8601String(),
      );

  /// [day]'s times and the letters its titles start with, or null when they
  /// can't be pinned down. BookOrbit splits days by the account's zone, so a
  /// guess at the times counts only if it holds as many books as the day does.
  Future<({ForkTitleDay day, Map<String, dynamic> letters})?> forkTitleDay(
    String libraryId, {
    required ForkDaySpan day,
    String? filter,
  }) async {
    final date = DateTime.tryParse(day.key);
    if (date == null) return null;
    final tried = <Duration>{};
    Future<({ForkTitleDay day, Map<String, dynamic> letters})?> first(
      Iterable<Duration> offsets,
    ) async {
      final fresh = offsets.where(tried.add).toList();
      final answers = await Future.wait([
        for (final offset in fresh)
          forkJumpBuckets(
            libraryId,
            sort: 'media.metadata.title',
            filter: filter,
            added: forkDayTimes(day.key, offset),
          ),
      ]);
      for (final (i, answer) in answers.indexed) {
        if (answer == null || answer['total'] != day.count) continue;
        final times = forkDayTimes(day.key, fresh[i])!;
        return (
          day: ForkTitleDay(
            key: day.key,
            index: day.index,
            count: day.count,
            from: times.from,
            to: times.to,
          ),
          letters: answer,
        );
      }
      return null;
    }

    final found = await first([date.timeZoneOffset, Duration.zero]);
    if (found != null) return found;
    // The account's zone is known only as of today, so its other half of the
    // year is an hour either side.
    final now = (await _forkAccountZone()).offset;
    const hour = Duration(hours: 1);
    return first([now, now + hour, now - hour]);
  }

  /// Where [day]'s tiles sit with series collapsed, or null. A series is dated
  /// by its newest book, so asking for the day alone would pull in series that
  /// belong to a later one. Counting the tiles after a moment doesn't: a series
  /// is there exactly when its newest book is.
  Future<ForkTitleDay?> forkCollapsedDay(
    String libraryId, {
    required ForkTitleDay day,
    required int total,
    required bool newestFirst,
    String? filter,
  }) async {
    final answers = await Future.wait([
      for (final moment in [
        day.from.subtract(const Duration(milliseconds: 1)),
        day.to,
      ])
        forkJumpBuckets(
          libraryId,
          sort: 'addedAt',
          desc: 1,
          filter: filter,
          collapseSeries: true,
          addedAfter: moment,
        ),
    ]);
    final since = answers[0]?['total'];
    final later = answers[1]?['total'];
    if (since is! int || later is! int || since > total || later > since) {
      return null;
    }
    return day.at(newestFirst ? later : total - since, since - later);
  }

  /// Where [day] sits in a listing that now holds [total] rows, or null on
  /// failure. A day whose books have all gone counts none.
  Future<ForkTitleDay?> forkMovedDay(
    String libraryId, {
    required ForkTitleDay day,
    required int total,
    required bool collapseSeries,
    required bool newestFirst,
    String? filter,
  }) async {
    if (collapseSeries) {
      return forkCollapsedDay(
        libraryId,
        day: day,
        total: total,
        newestFirst: newestFirst,
        filter: filter,
      );
    }
    final answers = await Future.wait([
      forkJumpBuckets(
        libraryId,
        sort: 'addedAt',
        desc: 1,
        filter: filter,
        added: (from: day.from, to: day.to),
      ),
      forkJumpBuckets(
        libraryId,
        sort: 'addedAt',
        desc: 1,
        filter: filter,
        addedAfter: day.to,
      ),
    ]);
    final count = answers[0]?['total'];
    final later = answers[1]?['total'];
    if (count is! int || later is! int || later + count > total) return null;
    return day.at(newestFirst ? later : total - later - count, count);
  }

  /// [count] of [day]'s books by title from [offset], with how many the day
  /// holds now, or null on failure.
  Future<ForkDayRows?> forkDayBooks(
    String libraryId, {
    required ForkTitleDay day,
    required int offset,
    required int count,
    String? filter,
  }) async {
    try {
      final translated = await _translateFilter(filter);
      if (translated.unsupported || translated.seriesId != null) return null;
      final ask = forkPagesFor(offset, count);
      final id = Uri.encodeComponent(libraryId);
      final answers = await Future.wait([
        for (final page in ask.pages)
          _boPost('/libraries/$id/books', {
            'filter': {
              'type': 'group',
              'join': 'AND',
              'rules': [
                ...translated.rules,
                _addedRule((from: day.from, to: day.to)),
              ],
            },
            'sort': _translateSort('media.metadata.title', false),
            'pagination': {'page': page, 'size': ask.size},
            if (translated.q != null) 'q': translated.q,
          }),
      ]);
      final cards = <Map<String, dynamic>>[];
      var total = day.count;
      for (final answer in answers) {
        if (answer is! Map) return null;
        final items = answer['items'];
        final held = answer['total'];
        if (items is! List || held is! int) return null;
        if (held != day.count) total = held;
        cards.addAll(items.whereType<Map<String, dynamic>>());
      }
      return (
        rows: [
          for (final card in cards.skip(ask.skip).take(count))
            _cardItem(card, libraryId: libraryId),
        ],
        total: total,
      );
    } catch (e) {
      debugPrint('[FastScroll] books of ${day.key} failed: $e');
      return null;
    }
  }
}
