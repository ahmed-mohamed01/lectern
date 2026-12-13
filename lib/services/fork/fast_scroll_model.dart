import 'dart:async';
import 'dart:collection';

import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import '../../utils/fuzzy_search.dart';

class ForkJumpBucket {
  final String key;
  final String rail;
  final String bubble;
  final int index;
  final bool major;

  /// The first day of a full month split into days: it carries the month's
  /// label, which gets its place on the rail before any other.
  final bool month;

  /// A letter inside a day listed by title.
  final bool letter;

  const ForkJumpBucket({
    required this.key,
    required this.rail,
    required this.bubble,
    required this.index,
    required this.major,
    this.month = false,
    this.letter = false,
  });

  ForkJumpBucket copyWith({
    String? key,
    String? rail,
    String? bubble,
    int? index,
    bool? major,
    bool? month,
    bool? letter,
  }) => ForkJumpBucket(
    key: key ?? this.key,
    rail: rail ?? this.rail,
    bubble: bubble ?? this.bubble,
    index: index ?? this.index,
    major: major ?? this.major,
    month: month ?? this.month,
    letter: letter ?? this.letter,
  );
}

/// Where the [at]th of [buckets] ends: the next one's first row, or the list's
/// end.
int forkBucketEnd(List<ForkJumpBucket> buckets, int at, int total) =>
    at + 1 < buckets.length ? buckets[at + 1].index : total;

const _unknown = '__unknown__';
const _noDate = 'No date';
final _letter = RegExp(r'^\p{L}$', unicode: true);
final _asciiLetter = RegExp(r'^[a-z]');
final _dateKey = RegExp(r'^(\d{1,4})(?:-(\d{2})(?:-(\d{2}))?)?$');
final _monthKey = RegExp(r'^\d{4}-\d{2}$');
final _yearKey = RegExp(r'^\d{4}$');
final _dayStart = RegExp(r'^\d{4}-\d{2}-\d{2}');
final _dateLocaleData = initializeDateFormatting();

List<ForkJumpBucket> forkJumpBucketsFromServer(
  Map<dynamic, dynamic> json, {
  required String locale,
  bool yearLabels = true,
}) {
  final total = json['total'];
  final rows = json['buckets'];
  final kind = json['kind'];
  if (total is! int ||
      rows is! List ||
      (kind != 'letter' && kind != 'category' && kind != 'temporal')) {
    return const [];
  }
  final granularity = json['granularity'];
  final unit = granularity is Map ? granularity['unit'] : null;
  final step = granularity is Map ? granularity['step'] : null;
  if (kind == 'temporal' &&
      ((unit != 'day' && unit != 'month' && unit != 'year') ||
          step is! int ||
          step < 1 ||
          step > 10000 ||
          (unit != 'year' && step != 1))) {
    return const [];
  }

  final entries = <({String key, String label, int index, bool unknown})>[];
  for (final row in rows) {
    if (row is! Map) continue;
    final key = row['key'];
    final label = row['label'];
    final index = row['index'];
    if (key is! String ||
        key.isEmpty ||
        label is! String ||
        label.isEmpty ||
        index is! int ||
        index < 0 ||
        index >= total) {
      continue;
    }
    entries.add((
      key: key,
      label: label,
      index: index,
      unknown: row['isUnknown'] == true || key == _unknown,
    ));
  }
  entries.sort((a, b) => a.index.compareTo(b.index));
  final years = <int>{};
  final keys = <String>{};
  final buckets = <ForkJumpBucket>[];
  for (final entry in entries) {
    if (buckets.isNotEmpty && buckets.last.index == entry.index) continue;
    if (keys.contains(entry.key)) continue;
    final bucket = switch (kind) {
      'temporal' => _temporalBucket(
        entry.unknown ? _unknown : entry.key,
        entry.index,
        unit as String,
        step as int,
        locale,
        years,
        yearLabels: yearLabels,
      ),
      'letter' => _labelBucket(entry.key, entry.key, entry.index),
      _ => _labelBucket(entry.key, entry.label, entry.index),
    };
    if (bucket == null) continue;
    keys.add(entry.key);
    buckets.add(bucket);
  }
  return buckets;
}

/// The first year worth asking for again by month, or null. BookOrbit answers
/// a whole listing in one unit, months only when it spans about five years, so
/// a few old books put thousands of recent ones under one year's label.
int? forkRecentFromYear(
  Map<dynamic, dynamic> json,
  List<ForkJumpBucket> years,
) {
  final granularity = json['granularity'];
  if (granularity is! Map ||
      granularity['unit'] != 'year' ||
      granularity['step'] != 1) {
    return null;
  }
  int? newest;
  for (final bucket in years) {
    final year = int.tryParse(bucket.key);
    if (year != null && (newest == null || year > newest)) newest = year;
  }
  return newest == null ? null : newest - 4;
}

/// [years] with those from [fromYear] on split into [recent]'s months (or
/// days). [recent] indexes the same listing narrowed to those years, so newest
/// first it starts at the same row, and oldest first it ends where the dated
/// rows do. Any year that doesn't line up (the library changed between the two
/// answers) keeps [years] as it was.
List<ForkJumpBucket> forkWithRecentMonths({
  required List<ForkJumpBucket> years,
  required int total,
  required List<ForkJumpBucket> recent,
  required int recentTotal,
  required int fromYear,
  required bool newestFirst,
}) {
  int? yearOf(ForkJumpBucket b) =>
      b.key == _unknown ? null : int.tryParse(b.key.split('-').first);
  var dated = total;
  for (final b in years) {
    if (b.key == _unknown) dated = b.index;
  }
  final shift = newestFirst ? 0 : dated - recentTotal;
  final split = [
    for (final b in recent)
      if ((yearOf(b) ?? 0) >= fromYear) b.copyWith(index: b.index + shift),
  ];
  final starts = <int, int>{};
  for (final b in split) {
    starts.putIfAbsent(yearOf(b)!, () => b.index);
  }
  final kept = <ForkJumpBucket>[];
  var replaced = 0;
  for (final b in years) {
    final year = yearOf(b);
    if (year == null || year < fromYear) {
      kept.add(b);
    } else if (starts[year] == b.index) {
      replaced++;
    } else {
      return years;
    }
  }
  if (replaced == 0 || replaced != starts.length) return years;
  return [...kept, ...split]..sort((a, b) => a.index.compareTo(b.index));
}

/// Months worth splitting into days: those holding over a fifth of the list
/// (a library imported in one go), the fullest first.
List<String> forkFullMonths(List<ForkJumpBucket> buckets, int total) {
  final sizes = <String, int>{};
  for (final (i, b) in buckets.indexed) {
    if (!_monthKey.hasMatch(b.key)) continue;
    final size = forkBucketEnd(buckets, i, total) - b.index;
    if (size * 5 > total) sizes[b.key] = size;
  }
  return sizes.keys.toList()..sort((a, b) => sizes[b]!.compareTo(sizes[a]!));
}

/// Years still labelled as a whole, the fullest first.
List<String> forkWholeYears(List<ForkJumpBucket> buckets, int total) {
  final sizes = <String, int>{
    for (final (i, b) in buckets.indexed)
      if (_yearKey.hasMatch(b.key))
        b.key: forkBucketEnd(buckets, i, total) - b.index,
  };
  return sizes.keys.toList()..sort((a, b) => sizes[b]!.compareTo(sizes[a]!));
}

/// [buckets] with [period] (a month or a year) split into [parts], which index
/// the listing narrowed to that period and a day either side. Anything that
/// doesn't fill the period exactly keeps [buckets]: the library changed, or a
/// collapsed series is dated by a book outside it.
List<ForkJumpBucket> forkWithParts({
  required List<ForkJumpBucket> buckets,
  required int total,
  required String period,
  required List<ForkJumpBucket> parts,
  required int partsTotal,
}) {
  final at = buckets.indexWhere((b) => b.key == period);
  if (at < 0) return buckets;
  final whole = buckets[at];
  final end = forkBucketEnd(buckets, at, total);
  final first = parts.indexWhere((b) => b.key.startsWith('$period-'));
  final last = parts.lastIndexWhere((b) => b.key.startsWith('$period-'));
  if (first < 0) return buckets;
  final stop = forkBucketEnd(parts, last, partsTotal);
  if (stop - parts[first].index != end - whole.index) return buckets;
  final shift = whole.index - parts[first].index;
  final month = _monthKey.hasMatch(period);
  return [
    ...buckets.take(at),
    for (final (i, b) in parts.sublist(first, last + 1).indexed)
      b.copyWith(
        // A month's own label stays at its first row, over the day's.
        rail: i == 0 && month ? whole.rail : b.rail,
        index: b.index + shift,
        major: i == 0 && whole.major,
        month: i == 0 && month,
      ),
    ...buckets.skip(at + 1),
  ];
}

ForkJumpBucket _labelBucket(
  String key,
  String label,
  int index, {
  bool major = true,
}) => ForkJumpBucket(
  key: key,
  rail: label,
  bubble: label,
  index: index,
  major: major,
);

ForkJumpBucket? _temporalBucket(
  String key,
  int index,
  String unit,
  int step,
  String locale,
  Set<int> years, {
  bool yearLabels = true,
}) {
  if (key == _unknown) return _labelBucket(key, _noDate, index, major: false);
  final match = _dateKey.firstMatch(key);
  if (match == null) return null;
  final monthPart = match[2];
  final dayPart = match[3];
  if ((unit != 'year') != (monthPart != null) ||
      (unit == 'day') != (dayPart != null)) {
    return null;
  }
  final year = int.parse(match[1]!);
  final month = monthPart == null ? 1 : int.parse(monthPart);
  final day = dayPart == null ? 1 : int.parse(dayPart);
  final date = DateTime.utc(year, month, day);
  if ((year == 0 && (unit != 'year' || step == 1)) ||
      date.year != year ||
      date.month != month ||
      date.day != day) {
    return null;
  }
  // intl populates the locale tables synchronously before returning its Future.
  unawaited(_dateLocaleData);
  final local = Intl.verifiedLocale(
    locale,
    DateFormat.localeExists,
    onFailure: (_) => 'en',
  );
  final yearLabel = DateFormat.y(local).format(date);
  if (unit == 'year') {
    final end = DateFormat.y(local).format(DateTime.utc(year + step - 1));
    return ForkJumpBucket(
      key: key,
      rail: yearLabel,
      bubble: step == 1 ? yearLabel : '$yearLabel–$end',
      index: index,
      major: true,
    );
  }
  final major = years.add(year) && yearLabels;
  final english = Intl.shortLocale(local ?? 'en') == 'en';
  final format = switch (unit) {
    'month' => DateFormat.yMMMM(local),
    _ when english => DateFormat('d MMMM y', local),
    _ => DateFormat.yMMMMd(local),
  };
  final label = format.format(date);
  return ForkJumpBucket(
    key: key,
    rail: label,
    bubble: label,
    index: index,
    major: major,
  );
}

/// '2026-07-16' as a label names it: '16 July 2026'.
String forkDayName(String key, {required String locale}) =>
    _temporalBucket(key, 0, 'day', 1, locale, {})?.bubble ?? key;

// The search normalizer handles common accents and ligatures. These groups
// cover additional Latin initials, including carons and Vietnamese tones.
const _latinInitials = <String, String>{
  'a': 'ăąǎǟǡǻȁȃȧạảấầẩẫậắằẳẵặ',
  'c': 'ćĉċč',
  'd': 'ďđð',
  'e': 'ĕėęěȅȇẹẻẽếềểễệ',
  'g': 'ĝğġģǧ',
  'h': 'ĥħ',
  'i': 'ĩĭįıǐȉȋỉị',
  'j': 'ĵ',
  'k': 'ķǩ',
  'l': 'ĺļľŀł',
  'n': 'ńņňŋǹ',
  'o': 'ŏőơǒǫǿȍȏȫȭȯȱọỏốồổỗộớờởỡợ',
  'r': 'ŕŗřȑȓ',
  's': 'śŝşšș',
  't': 'ţťŧțþ',
  'u': 'ũŭůűųưǔǖǘǚǜȕȗụủứừửữự',
  'w': 'ŵẁẃẅ',
  'y': 'ŷȳỳỵỷỹ',
  'z': 'źżž',
};

/// The letter [name] is filed under, or `#`.
String forkInitial(String name) {
  final trimmed = name.trimLeft();
  if (trimmed.isEmpty) return '#';
  final first = String.fromCharCode(trimmed.runes.first);
  if (!_letter.hasMatch(first)) return '#';
  final normalized = normalizeForSearch(first);
  if (_asciiLetter.hasMatch(normalized)) return normalized[0].toUpperCase();
  final lower = first.toLowerCase();
  for (final entry in _latinInitials.entries) {
    if (entry.value.contains(lower)) return entry.key.toUpperCase();
  }
  return first.toUpperCase();
}

List<ForkJumpBucket> forkLetterBuckets(Iterable<String> names) {
  final seen = <String>{};
  return [
    for (final (index, name) in names.indexed)
      if (forkInitial(name) case final key when seen.add(key))
        _labelBucket(key, key, index),
  ];
}

List<ForkJumpBucket> forkDateBuckets(
  Iterable<int?> epochMs, {
  required String locale,
}) {
  final dates = [
    for (final ms in epochMs)
      ms == null || ms.abs() > 8640000000000000
          ? null
          : DateTime.fromMillisecondsSinceEpoch(ms),
  ];
  return _memoryDates(
    [
      for (final date in dates)
        if (date == null)
          _unknown
        else
          '${date.year.toString().padLeft(4, '0')}-'
              '${date.month.toString().padLeft(2, '0')}',
    ],
    'month',
    locale,
  );
}

List<ForkJumpBucket> forkYearBuckets(
  Iterable<int?> values, {
  required String locale,
}) => _memoryDates(
  [
    for (final year in values)
      if (year != null && year > 0 && year <= 9999) '$year' else _unknown,
  ],
  'year',
  locale,
);

List<ForkJumpBucket> _memoryDates(
  List<String> keys,
  String unit,
  String locale,
) {
  final seen = <String>{};
  final years = <int>{};
  final buckets = <ForkJumpBucket>[];
  for (final (index, key) in keys.indexed) {
    if (!seen.add(key)) continue;
    final bucket = _temporalBucket(key, index, unit, 1, locale, years);
    if (bucket != null) buckets.add(bucket);
  }
  return buckets;
}

typedef ForkRailLabel = ({ForkJumpBucket bucket, double position});

List<ForkRailLabel> forkRailLabels(
  List<ForkJumpBucket> buckets, {
  required int total,
  required double height,
  required double minGap,
}) {
  if (total <= 0 || height <= 0) return const [];
  final labels = <ForkRailLabel>[];
  // A full month first, then where each year starts, then other months, days
  // (the fullest first, so one stray book can't stand for an import) and the
  // letters inside them.
  int rank(ForkJumpBucket b) => b.month
      ? 0
      : b.major
      ? 1
      : b.letter
      ? 4
      : _dayStart.hasMatch(b.key)
      ? 3
      : 2;
  final ranked = <List<({ForkJumpBucket bucket, int size})>>[
    [],
    [],
    [],
    [],
    [],
  ];
  var end = total;
  for (final bucket in buckets.reversed) {
    if (bucket.index < 0 || bucket.index >= total) continue;
    // The rest of a month after one of its days was cut out: named already.
    if (bucket.rail.isEmpty) {
      end = bucket.index;
      continue;
    }
    ranked[rank(bucket)].add((bucket: bucket, size: end - bucket.index));
    if (!bucket.letter) end = bucket.index;
  }
  for (final (i, group) in ranked.indexed) {
    group.sort((a, b) {
      final bySize = i == 3 ? b.size.compareTo(a.size) : 0;
      return bySize != 0 ? bySize : a.bucket.index.compareTo(b.bucket.index);
    });
    for (final (:bucket, size: _) in group) {
      final position = bucket.index / total * height;
      if (labels.every(
        (other) => (other.position - position).abs() >= minGap,
      )) {
        labels.add((bucket: bucket, position: position));
      }
    }
  }
  return labels..sort((a, b) => a.position.compareTo(b.position));
}

ForkJumpBucket? forkBucketAt(List<ForkJumpBucket> buckets, int index) {
  var low = 0;
  var high = buckets.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (buckets[mid].index <= index) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  return low == 0 ? null : buckets[low - 1];
}

class ForkSparsePages {
  static const pageSize = 80;
  Object? _listing;
  int _total = 0;
  final _pages = SplayTreeMap<int, List<Map<String, dynamic>>>();
  final _loading = <int>{};
  final _failed = <int>{};

  /// Moves on with every change to the pages held.
  int get revision => _revision;
  int _revision = 0;

  int get total => _total;
  bool get hasPages => _pages.isNotEmpty;

  void reset(Object? listing, int total) {
    if (_listing == listing && _total == total) return;
    _listing = listing;
    _total = total;
    _revision++;
    _pages.clear();
    _loading.clear();
    _failed.clear();
  }

  Map<String, dynamic>? itemAt(int index) {
    if (index < 0 || index >= total) return null;
    final page = _pages[index ~/ pageSize];
    final offset = index % pageSize;
    return page != null && offset < page.length ? page[offset] : null;
  }

  void put(int page, List<Map<String, dynamic>> items) {
    _loading.remove(page);
    _failed.remove(page);
    _pages[page] = items;
    _revision++;
  }

  void markLoading(int page) => _loading.add(page);
  void markFailed(int page) {
    _loading.remove(page);
    _failed.add(page);
  }

  void clearFailed(int page) => _failed.remove(page);

  /// Callers supply wishes in priority order.
  List<int> pagesFor(Set<int> wanted, int loadedCount) => [
    ...{
      for (final index in wanted)
        if (index >= loadedCount &&
            index < total &&
            itemAt(index) == null &&
            !_loading.contains(index ~/ pageSize) &&
            !_failed.contains(index ~/ pageSize))
          index ~/ pageSize,
    },
  ];

  List<Map<String, dynamic>> extras(Set<String> ids) {
    final seen = {...ids};
    return [
      for (final page in _pages.values)
        for (final item in page)
          if (item['id'] case final String id when seen.add(id)) item,
    ];
  }
}

/// When to read the labels again after the library changed: once for each new
/// total, and after a failure again, less and less often.
class ForkReadAgain {
  static const _first = Duration(seconds: 2);
  static const _longest = Duration(minutes: 1);

  int? _total;
  Duration? _next;
  Duration _wait = _first;

  /// Whether to read them for [total] now. Counts the read as on its way.
  bool start(int total, Duration now) {
    if (_total != total) {
      _total = total;
      _wait = _first;
    } else if (_next == null || now < _next!) {
      return false;
    }
    _next = null;
    return true;
  }

  void failed(int total, Duration now) {
    if (_total != total) return;
    _next = now + _wait;
    _wait = _wait * 2 > _longest ? _longest : _wait * 2;
  }
}

/// Why [forkFillInOrder] stopped.
enum ForkFillEnd { done, left, waiting, failed }

/// Loads a tab's pages one after another until [look] says it has them all.
/// `left` means the reader went elsewhere, `waiting` that a page was already on
/// its way, `failed` that one didn't come.
Future<ForkFillEnd> forkFillInOrder({
  required bool Function() current,
  required ({bool loading, bool done, int page}) Function() look,
  required Future<void> Function() load,
  required Future<void> Function() frame,
}) async {
  while (current()) {
    final before = look();
    if (before.done) return ForkFillEnd.done;
    if (before.loading) return ForkFillEnd.waiting;
    await load();
    if (!current()) break;
    if (look().page == before.page) return ForkFillEnd.failed;
    // Let Flutter lay out the next page so gestures and tab changes can
    // interrupt the fill even if the loader answers from memory.
    await frame();
  }
  return ForkFillEnd.left;
}
