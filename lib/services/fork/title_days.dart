import '../../utils/fuzzy_search.dart';
import 'fast_scroll_model.dart';

// Fork-owned: days that hold a lot of the Library (an import) listed by title
// instead of by the second each book arrived. BookOrbit can't sort by day and
// then title, so a page that reaches into such a day is put together from the
// listing and from that day's own books. Pure Dart. See FORK_NOTES.md.

/// Fewer books than this fill a couple of screens, and newest first reads fine.
const forkTitleDayBooks = 60;

final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// One day's place in the listing, and the times it runs between.
class ForkTitleDay {
  final String key;
  final int index;
  final int count;
  final DateTime from;
  final DateTime to;

  const ForkTitleDay({
    required this.key,
    required this.index,
    required this.count,
    required this.from,
    required this.to,
  });

  ForkTitleDay at(int index, int count) =>
      ForkTitleDay(key: key, index: index, count: count, from: from, to: to);
}

/// A day's first row and how many it holds, as the labels give them.
typedef ForkDaySpan = ({String key, int index, int count});

/// Some of a day's books by title, and how many the day holds.
typedef ForkDayRows = ({List<Map<String, dynamic>> rows, int total});

/// A run of rows from the listing ([day] null, [offset] into the listing) or
/// from one day by title ([offset] into that day).
typedef ForkPagePart = ({ForkTitleDay? day, int offset, int count});

List<ForkDaySpan> forkBigDays(
  List<ForkJumpBucket> buckets,
  int total,
) => [
  for (final (i, b) in buckets.indexed)
    if (_day.hasMatch(b.key))
      if (forkBucketEnd(buckets, i, total) - b.index case final count
          when count >= forkTitleDayBooks)
        (key: b.key, index: b.index, count: count),
];

/// When [day] starts and ends, [offset] from UTC. BookOrbit's range includes
/// both ends, so the last one is a millisecond short of the next day.
({DateTime from, DateTime to})? forkDayTimes(String day, Duration offset) {
  final start = DateTime.tryParse('${day}T00:00Z');
  if (start == null) return null;
  final from = start.subtract(offset);
  return (
    from: from,
    to: from.add(const Duration(days: 1) - const Duration(milliseconds: 1)),
  );
}

/// Rows [offset] to [offset] + [limit] of the listing, cut at the edges of
/// [days], which are in listing order.
List<ForkPagePart> forkPageParts(
  int offset,
  int limit,
  int total,
  List<ForkTitleDay> days,
) {
  final end = offset + limit < total ? offset + limit : total;
  final parts = <ForkPagePart>[];
  var at = offset;
  for (final day in days) {
    final dayEnd = day.index + day.count;
    if (dayEnd <= at || day.index >= end) continue;
    if (day.index > at) {
      parts.add((day: null, offset: at, count: day.index - at));
      at = day.index;
    }
    final stop = dayEnd < end ? dayEnd : end;
    parts.add((day: day, offset: at - day.index, count: stop - at));
    at = stop;
  }
  if (at < end) parts.add((day: null, offset: at, count: end - at));
  return parts;
}

/// The pages to ask for to get [count] rows from [offset]: the smallest one
/// that holds them all, or two side by side. [skip] rows lead the first.
({List<int> pages, int size, int skip}) forkPagesFor(int offset, int count) {
  for (var size = count; size <= 200; size++) {
    final page = offset ~/ size;
    if ((offset + count - 1) ~/ size == page) {
      return (pages: [page], size: size, skip: offset % size);
    }
  }
  final page = offset ~/ count;
  return (pages: [page, page + 1], size: count, skip: offset % count);
}

/// The first row a day listed by title could reach. Rows above it are newest
/// first whatever the days turn out to be, so they needn't wait for them.
int forkTitleDaysFrom(List<ForkJumpBucket> buckets, int total) {
  final full = forkFullMonths(buckets, total).toSet();
  for (final b in buckets) {
    if (full.contains(b.key) || !b.key.contains('-') && b.key.length == 4) {
      return b.index;
    }
    if (_day.hasMatch(b.key)) return b.index;
  }
  return total;
}

/// [buckets] with [day] cut out of the month or day its rows sit in. With
/// series collapsed, only big days are known by place, so what is left of the
/// month on either side keeps the month's name.
List<ForkJumpBucket> forkWithDay(
  List<ForkJumpBucket> buckets,
  int total,
  ForkTitleDay day, {
  required String label,
}) {
  final end = day.index + day.count;
  final over = forkBucketAt(buckets, day.index);
  final after = end < total ? forkBucketAt(buckets, end) : null;
  if (over == null) return buckets;
  final month = over.key == day.key.substring(0, 7);
  final atStart = over.index == day.index;
  return [
    for (final b in buckets)
      if (b.index < day.index)
        identical(b, over) && month
            ? b.copyWith(month: true)
            : b,
    ForkJumpBucket(
      key: day.key,
      rail: atStart && month ? over.rail : label,
      bubble: label,
      index: day.index,
      major: atStart && over.major,
      month: atStart && month,
    ),
    if (after != null && after.index < end)
      after.copyWith(
        key: '${after.key}/$end',
        rail: '',
        index: end,
        major: false,
        month: false,
      ),
    for (final b in buckets)
      if (b.index >= end) b,
  ];
}

/// The order [names] go in by title: numbers and signs, then letters with
/// accents ignored, as the labels file them. Returns indexes into [names].
List<int> forkTitleOrder(List<String> names) {
  final keys = [
    for (final name in names)
      (forkInitial(name), normalizeForSearch(name.trim())),
  ];
  return List.generate(names.length, (i) => i)..sort((a, b) {
    final letter = keys[a].$1.compareTo(keys[b].$1);
    if (letter != 0) return letter;
    final name = keys[a].$2.compareTo(keys[b].$2);
    return name != 0 ? name : a.compareTo(b);
  });
}

/// [buckets] with [day] split into the letters its titles start with.
List<ForkJumpBucket> forkWithLetters(
  List<ForkJumpBucket> buckets,
  ForkTitleDay day,
  List<ForkJumpBucket> letters,
) {
  final at = buckets.indexWhere((b) => b.key == day.key);
  if (at < 0 || letters.isEmpty || letters.first.index != 0) return buckets;
  final whole = buckets[at];
  return [
    ...buckets.take(at),
    for (final (i, letter) in letters.indexed)
      ForkJumpBucket(
        key: '${day.key}/${letter.key}',
        // The day (or month) keeps its own label at its first row.
        rail: i == 0 ? whole.rail : letter.rail,
        bubble: '${whole.bubble} · ${letter.bubble}',
        index: whole.index + letter.index,
        major: i == 0 && whole.major,
        month: i == 0 && whole.month,
        letter: i > 0,
      ),
    ...buckets.skip(at + 1),
  ];
}
