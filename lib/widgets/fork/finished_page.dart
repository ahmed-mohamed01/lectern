import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../services/api_service.dart';
import '../../services/ebook_cache.dart';
import '../../services/fork/book_end_next.dart';
import '../../services/fork/cover_cache.dart';
import '../../services/fork/theme/theme_store.dart';
import '../ebook_router.dart' show canReadEbook;
import '../series_books_sheet.dart' show forkSortSeriesBooksByServerOrder;

// The reader reaches all the finished page needs through this one import.
export '../../services/fork/book_end_next.dart' show forkBookTitle;
export '../ebook_router.dart' show canReadEbook, openEbookReader;

// Fork-owned: the page after a book's last one. "You have finished", and a
// card with the next book in the series, or a few from the Discover shelf
// when there is none. See FORK_NOTES.md.

const _kFinished = 'You have finished';
const _kNextInSeries = 'Next in the series';
const _kDiscover = 'Discover something new';
const _kStartReading = 'Start reading';
const _kRead = 'Read';
const _kViewBook = 'View book';
const _kView = 'View';

/// What the finished page shows besides the title: the book just read, and
/// either the next book in its series or a few picks.
class ForkAfterBook {
  const ForkAfterBook({
    this.author = '',
    this.next,
    this.nextPlace = '',
    this.picks = const [],
    this.failed = false,
  });

  final String author;
  final Map<String, dynamic>? next;

  /// "Book 2 · Anne of Green Gables".
  final String nextPlace;
  final List<Map<String, dynamic>> picks;

  /// Something could not be read, so this is worth looking up again.
  final bool failed;

  bool get isEmpty => next == null && picks.isEmpty;
}

/// Whether [book], whole or as a shelf lists it, has an ebook the app opens.
bool forkReadable(Map<String, dynamic> book) {
  final file = resolveEbookFile(book);
  if (file != null) return canReadEbook(file);
  final media = book['media'];
  final format = media is Map ? media['ebookFormat'] : null;
  return format is String && canReadEbook({'ebookFormat': format});
}

/// Looks up what comes after [itemId]. Throws nothing. A series that could
/// not be read offers nothing rather than picks, as it may well go on.
Future<ForkAfterBook> forkLoadAfterBook(
  ApiService api,
  String itemId, {
  required bool Function(Map<String, dynamic> book) finished,
}) async {
  try {
    final item = await api.getLibraryItem(itemId);
    if (item == null) return const ForkAfterBook(failed: true);
    final author = forkBookAuthor(item);
    final library = item['libraryId'];
    if (library is! String) return ForkAfterBook(author: author);
    for (final place in forkSeriesPlaces(item)) {
      final books = [
        for (final b in await api.getAllBooksBySeries(library, place.id))
          if (b is Map<String, dynamic>) b,
      ];
      // A request that failed comes back as an empty list, and this book is
      // always in its own series.
      if (!books.any((b) => '${b['id']}' == itemId)) {
        return ForkAfterBook(author: author, failed: true);
      }
      final next = forkNextInSeries(
        forkSortSeriesBooksByServerOrder(books)
            ? books
            : forkBySeriesNumber(books, place.id),
        currentId: itemId,
        seriesId: place.id,
        finished: finished,
        readable: forkReadable,
      );
      if (next == null) continue;
      final number = forkNumberIn(next, place.id);
      return ForkAfterBook(
        author: author,
        next: next,
        nextPlace: [
          if (number != null) 'Book $number',
          if (place.name.isNotEmpty) place.name,
        ].join(' · '),
      );
    }
    final shelves = await api.getPersonalizedView(
      library,
      shelves: const ['discover'],
      limit: 20,
    );
    return ForkAfterBook(
      author: author,
      failed: shelves == null,
      picks: forkDiscoverPicks(
        shelves,
        currentId: itemId,
        finished: finished,
        readable: forkReadable,
      ),
    );
  } catch (e) {
    debugPrint('[BookEnd] could not look up what comes after $itemId: $e');
    return const ForkAfterBook(failed: true);
  }
}

/// The cover the finished page draws for [itemId], the ebook's own where the
/// server has one. One provider, so a cover readied ahead is the one drawn.
ImageProvider forkFinishedCover(ApiService api, String itemId) =>
    CachedNetworkImageProvider(
      api.getCoverUrl(itemId, width: 400, coverSlot: 'ebook'),
      headers: api.mediaHeaders,
      cacheManager: CoverCache.instance,
    );

/// Whether a reader is at its book's last page or past it, on the finished
/// page. One per open reader.
class ForkBookEnd extends ChangeNotifier {
  /// The web view whose messages are listened to.
  Object? page;

  /// The page shown is the book's last.
  bool atEnd = false;

  /// The finished page is up.
  bool shown = false;

  /// The last [show] happens at once: a drawn turn plays over it, or turns
  /// are off.
  bool instant = true;

  /// When the page last moved by request, as the web view counts it, and
  /// when that was as the finished page came up.
  num movedAt = 0;
  num _shownMovedAt = 0;
  bool get movedSince => movedAt != _shownMovedAt;

  /// The page moved, or was laid out again. Within a moment of coming up that
  /// is the last turn or sentence still arriving.
  void moved(num at) {
    movedAt = at;
    if (justCameUp) _shownMovedAt = at;
  }

  /// How the finger let go, and in which run, should it lift before its turn
  /// is ready to follow it.
  (int, bool)? letGo;

  /// How the finger of drag [run] let go, or null while it still holds the
  /// page. It may have lifted before the drag began, while the turn before
  /// was settling: [held] is false then, and [decision] is how it lifted
  /// unless another touch has cleared that.
  bool? lifted(int run, {required bool held, bool? decision}) {
    final gone = letGo;
    if (gone != null && gone.$1 == run) return gone.$2;
    return held ? null : decision ?? false;
  }

  /// A quick tap of the reader's own waits behind a turn.
  bool ownTurnWaits = false;

  /// A TV remote starts here.
  final firstButton = FocusNode(debugLabel: 'finished page');

  /// Gives the last page its time after auto scroll stopped on it.
  Timer? lastPage;

  /// The run of the drag turning to or from the finished page.
  int? dragRun;

  Future<void>? loading;

  /// The cover of the book just read, readied apart from what comes next.
  Future<void>? cover;

  /// Lookups that failed. A server that keeps failing is left alone.
  int failures = 0;
  ForkAfterBook after = const ForkAfterBook();

  /// [after] as it was when the page came up: nothing arrives on it late.
  ForkAfterBook shownAfter = const ForkAfterBook();

  /// The page's own area, pictured for a turn back that dissolves it.
  final picture = GlobalKey();

  DateTime? _cameUpAt;

  /// A drawn turn onto the page has played out: [justCameUp] counts from here.
  void landed() {
    if (shown) _cameUpAt = DateTime.now();
  }

  /// The page came up a moment ago. The web view repeats a tap up to half a
  /// second late, and not always on the side it was made, so a tap back now
  /// is likely the one that turned here.
  bool get justCameUp {
    final at = _cameUpAt;
    return at != null &&
        DateTime.now().difference(at) < const Duration(milliseconds: 900);
  }

  bool takes(bool forward) => shown || (forward && atEnd);

  void show(bool value, {bool instant = true}) {
    if (shown == value) return;
    if (value) {
      shownAfter = after;
      _shownMovedAt = movedAt;
      lastPage?.cancel();
    }
    shown = value;
    this.instant = instant;
    landed();
    notifyListeners();
  }

  @override
  void dispose() {
    lastPage?.cancel();
    firstButton.dispose();
    super.dispose();
  }

  Future<ui.Image?> takePicture(double pixelRatio) async {
    final box = picture.currentContext?.findRenderObject();
    return box is RenderRepaintBoundary
        ? box.toImage(pixelRatio: pixelRatio)
        : null;
  }
}

/// Lays the finished page over the reader's while [end] says so, sliding it
/// in from the side pages come from unless a drawn turn plays instead.
class ForkFinishedLayer extends StatefulWidget {
  const ForkFinishedLayer({
    super.key,
    required this.end,
    required this.from,
    required this.dragBack,
    required this.child,
  });

  final ForkBookEnd end;

  /// Where the page waits out of sight, in page sizes: (1, 0) is the right.
  final Offset from;

  /// The page itself follows a finger pulling it back. Off for drawn turns,
  /// which the reader drags.
  final bool dragBack;
  final WidgetBuilder child;

  @override
  State<ForkFinishedLayer> createState() => _ForkFinishedLayerState();
}

class _ForkFinishedLayerState extends State<ForkFinishedLayer>
    with SingleTickerProviderStateMixin {
  static const _turn = Duration(milliseconds: 280);
  late final _in = AnimationController(
    vsync: this,
    duration: _turn,
    value: widget.end.shown ? 1 : 0,
  );

  @override
  void initState() {
    super.initState();
    widget.end.addListener(_changed);
  }

  @override
  void dispose() {
    widget.end.removeListener(_changed);
    _in.dispose();
    super.dispose();
  }

  void _changed() {
    final to = widget.end.shown ? 1.0 : 0.0;
    if (widget.end.instant || MediaQuery.disableAnimationsOf(context)) {
      _in.value = to;
    } else {
      unawaited(_in.animateTo(to, curve: Curves.easeOutCubic));
    }
    // Shown again with other books on it.
    setState(() {});
  }

  /// How far a finger has pulled the page back, as a share of its width, when
  /// turns don't animate: it stays where it is until the finger lifts.
  double _pulled = 0;

  void _drag(double delta, double extent) {
    if (extent <= 0) return;
    final back = delta * (widget.from.dx + widget.from.dy) / extent;
    if (widget.end.instant) {
      _pulled += back;
    } else {
      _in.value -= back;
    }
  }

  void _letGo(double velocity) {
    final back = velocity * (widget.from.dx + widget.from.dy);
    final instant = widget.end.instant;
    final gone = instant ? _pulled : 1 - _in.value;
    _pulled = 0;
    if (back > 300 || (back > -300 && gone > 0.2)) {
      widget.end.show(false, instant: instant);
    } else if (!instant) {
      unawaited(_in.animateTo(1, curve: Curves.easeOutCubic));
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _in,
    child: Builder(builder: widget.child),
    builder: (context, child) {
      if (_in.value == 0 && !widget.end.shown) return const SizedBox.shrink();
      final sideways = widget.from.dx != 0;
      // A screen reader would still find the page beneath.
      return BlockSemantics(
        child: LayoutBuilder(
          builder: (context, box) => _pulledPastTop(
            box.maxHeight,
            FractionalTranslation(
              translation: widget.from * (1 - _in.value),
              child: GestureDetector(
                onHorizontalDragUpdate: widget.dragBack && sideways
                    ? (d) => _drag(d.delta.dx, box.maxWidth)
                    : null,
                onHorizontalDragEnd: widget.dragBack && sideways
                    ? (d) => _letGo(d.velocity.pixelsPerSecond.dx)
                    : null,
                onVerticalDragUpdate: widget.dragBack && !sideways
                    ? (d) => _drag(d.delta.dy, box.maxHeight)
                    : null,
                onVerticalDragEnd: widget.dragBack && !sideways
                    ? (d) => _letGo(d.velocity.pixelsPerSecond.dy)
                    : null,
                child: child,
              ),
            ),
          ),
        ),
      );
    },
  );

  /// Text too long for the page scrolls, and takes the finger with it. Pulled
  /// on past its top, it puts the page away as a pull elsewhere does.
  Widget _pulledPastTop(double height, Widget child) {
    if (!widget.dragBack || widget.from.dx != 0) return child;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is OverscrollNotification &&
            n.overscroll < 0 &&
            n.dragDetails != null) {
          _pastTop = true;
          _drag(-n.overscroll, height);
        } else if (n is ScrollEndNotification && _pastTop) {
          _pastTop = false;
          _letGo(n.dragDetails?.velocity.pixelsPerSecond.dy ?? 0);
        }
        return false;
      },
      child: child,
    );
  }

  bool _pastTop = false;
}

/// The page itself, in the reader's colours.
class ForkFinishedPage extends StatelessWidget {
  const ForkFinishedPage({
    super.key,
    required this.title,
    required this.after,
    required this.background,
    required this.ink,
    required this.cover,
    required this.onOpen,
    this.flat = false,
    this.firstButton,
  });

  final String title;
  final ForkAfterBook after;
  final Color background;
  final Color ink;

  /// The cover of a book by id; null is the book just read.
  final ImageProvider? Function(String? id) cover;
  final void Function(Map<String, dynamic> book) onOpen;

  /// No shadow: an e-ink screen smears it.
  final bool flat;

  final FocusNode? firstButton;

  Color get _quiet => Color.lerp(ink, background, 0.28)!;

  Color get _card => background.computeLuminance() > 0.5
      ? Color.lerp(background, Colors.white, 0.8)!
      : Color.alphaBlend(ink.withValues(alpha: 0.08), background);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth > box.maxHeight && box.maxWidth > 560;
      final message = Center(
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: _message(wide),
        ),
      );
      if (after.isEmpty) return message;
      final card = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          // Room for the card's shadow inside the scroll's clip.
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 24),
          child: _cardOf(context),
        ),
      );
      if (wide) {
        return Row(
          children: [
            Expanded(child: message),
            Expanded(child: Center(child: card)),
          ],
        );
      }
      return Column(
        children: [
          Expanded(child: message),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.6),
            child: card,
          ),
        ],
      );
    },
  );

  Widget _message(bool wide) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _cover(null, wide ? 96 : 124),
        const SizedBox(height: 24),
        Text(_kFinished, style: TextStyle(fontSize: 16, color: _quiet)),
        const SizedBox(height: 6),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: ForkTheme.serifFont,
            fontSize: 30,
            height: 1.15,
            fontWeight: FontWeight.w700,
            color: ink,
          ),
        ),
        if (after.author.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            after.author,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: _quiet),
          ),
        ],
      ],
    ),
  );

  Widget _cardOf(BuildContext context) {
    final next = after.next;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ink.withValues(alpha: flat ? 0.6 : 0.1)),
        boxShadow: [
          if (!flat)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            next != null ? _kNextInSeries : _kDiscover,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: _quiet,
            ),
          ),
          const SizedBox(height: 12),
          if (next != null) _nextBook(next) else _picks(),
        ],
      ),
    );
  }

  Widget _nextBook(Map<String, dynamic> book) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      _cover('${book['id']}', 84),
      const SizedBox(width: 16),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              forkBookTitle(book),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: ForkTheme.serifFont,
                fontSize: 19,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
            if (after.nextPlace.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                after.nextPlace,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, height: 1.35, color: _quiet),
              ),
            ],
            const SizedBox(height: 12),
            _button(forkReadable(book) ? _kStartReading : _kViewBook, book),
          ],
        ),
      ),
    ],
  );

  Widget _picks() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (i, book) in after.picks.indexed) ...[
        if (i > 0) const SizedBox(width: 12),
        Expanded(
          child: Column(
            children: [
              LayoutBuilder(
                builder: (_, box) => _cover(
                  '${book['id']}',
                  box.maxWidth.clamp(0, 110).toDouble(),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 38,
                child: Text(
                  forkBookTitle(book),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(fontSize: 14, height: 1.25, color: ink),
                ),
              ),
              const SizedBox(height: 8),
              _button(forkReadable(book) ? _kRead : _kView, book),
            ],
          ),
        ),
      ],
    ],
  );

  Widget _button(String label, Map<String, dynamic> book) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      focusNode: identical(book, after.next ?? after.picks.firstOrNull)
          ? firstButton
          : null,
      style: FilledButton.styleFrom(
        backgroundColor: ink,
        foregroundColor: background,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onPressed: () => onOpen(book),
      child: Text(
        label,
        semanticsLabel: '$label: ${forkBookTitle(book)}',
        maxLines: 1,
      ),
    ),
  );

  Widget _cover(String? id, double width) {
    final image = cover(id);
    final blank = Icon(
      Icons.menu_book_rounded,
      size: width * 0.3,
      color: _quiet,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: Container(
        width: width,
        height: width * 1.5,
        color: ink.withValues(alpha: 0.08),
        child: image == null
            ? blank
            : Image(
                image: image,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => blank,
              ),
      ),
    );
  }
}
