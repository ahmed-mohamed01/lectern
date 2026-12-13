part of '../library_screen.dart';

final _forkFastLibraries = Expando<_ForkLibraryFastScroll>();

/// A Books listing. Without its client, which is replaced each time the sign-in
/// is renewed while the listing stays open.
typedef _ForkBooksRequest = ({
  String library,
  String sort,
  int desc,
  String? filter,
  bool collapse,
});

class _ForkLibraryFastScroll {
  static const fillLimit = 3000;

  final view = ForkFastScroll();
  Object? active;
  Object activeVersion = Object();
  Object? bookKey;
  Object bookVersion = Object();
  Object offsetVersion = Object();
  _ForkBooksRequest? request;
  int orderedTotal = 0;
  int orderedPage = 0;

  /// The open listing's one order.
  var titles = ForkTitleListing();

  /// BookOrbit's labels for a listing of [bucketTotal] rows, and the same with
  /// the days listed by title split into letters.
  List<ForkJumpBucket> serverBuckets = const [];
  List<ForkJumpBucket> titledBuckets = const [];
  int? bucketTotal;
  Object labelRead = Object();
  var readAgain = ForkReadAgain();
  final clock = Stopwatch()..start();

  Object? extrasKey;
  List<Map<String, dynamic>> extras = const [];
  int expectedAuthors = 0;
  List<ForkJumpBucket> memoryBuckets = const [];
  Object? memoryVersion;
  bool fillWanted = false;
  bool fillStarted = false;
  bool pumpScheduled = false;
  int inFlight = 0;
  final retries = <int, Timer>{};
  final retried = <int>{};
  final exhausted = <int>{};

  List<ForkJumpBucket> labels(int total) => bucketTotal != total
      ? const []
      : titles.order.days.isEmpty
      ? serverBuckets
      : titledBuckets;

  void resetOffsets(int total) {
    offsetVersion = Object();
    view.sparse.reset(offsetVersion, total);
    view.resetGridGeometry();
    for (final timer in retries.values) {
      timer.cancel();
    }
    retries.clear();
    retried.clear();
    exhausted.clear();
  }

  void changeActive(Object? key) {
    if (active == key) return;
    active = key;
    activeVersion = Object();
    fillWanted = false;
    fillStarted = false;
    memoryVersion = null;
    memoryBuckets = const [];
    expectedAuthors = 0;
    view.resetHandle();
  }

  void dispose() {
    for (final timer in retries.values) {
      timer.cancel();
    }
    view.dispose();
  }
}

extension _ForkLibraryFastScrollHooks on LibraryScreenState {
  bool _forkFastEligible(LibraryProvider lib) =>
      AppPlatform.isMobile &&
      !AppPlatform.isTv &&
      ServerBackend.active.isBookOrbit &&
      !lib.isPodcastLibrary &&
      lib.selectedLibraryId != null &&
      lib.selectedLibraryId != ApiService.watchlistLibraryId &&
      MediaQuery.sizeOf(context).shortestSide < 600 &&
      !isDesktopWorkspace(context);

  bool get _forkFastVisibleTab =>
      !_isInSearchMode &&
      !_forkSearchOpen &&
      !_forkRequestsOn &&
      _currentTab <= 2;

  Object _forkFastKey(LibraryProvider lib, int tab) {
    final auth = context.read<AuthProvider>();
    return (
      // Not the address in use: the same server at home and away.
      auth.serverUrl,
      auth.userId,
      auth.username,
      lib.selectedLibraryId,
      lib.isOffline,
      tab,
      switch (tab) {
        1 => (_seriesSort, _seriesSortAsc, _seriesFilter),
        2 => (_authorSort, _authorSortAsc, _authorsGen),
        _ => (
          _sort,
          _sortAsc,
          _filter,
          _genreFilter,
          _tagFilter,
          _filterValue,
          _missingMetadataFilter,
          _collapseSeries,
          _hideEbookOnly,
        ),
      },
    );
  }

  _ForkLibraryFastScroll _forkFastState() {
    final existing = _forkFastLibraries[this];
    if (existing != null) return existing;
    final state = _ForkLibraryFastScroll();
    _forkFastLibraries[this] = state;
    state.view.onWishesChanged = () => _forkScheduleSparse(state);
    state.view.moving.addListener(() {
      if (!state.view.moving.value) _forkScheduleSparse(state);
    });
    return state;
  }

  void _forkDisposeFastScroll() {
    ForkFastScroll.books[_scrollController] = null;
    _forkFastLibraries[this]?.dispose();
    _forkFastLibraries[this] = null;
  }

  void _forkFastRebuild() {
    // ignore: invalid_use_of_protected_member
    setState(() {});
  }

  void _forkConfigureFastBooks(
    LibraryProvider lib,
    ApiService api,
    String? filter,
    String sort,
    int desc,
  ) {
    if (!_forkFastEligible(lib) || api is! BookOrbitApiService) return;
    final state = _forkFastState();
    final key = _forkFastKey(lib, 0);
    // A first page starts over, its retry too: the labels it lacked are asked
    // for again along with it.
    if (state.bookKey != key || (_page == 0 && _items.isEmpty)) {
      state.bookKey = key;
      state.bookVersion = Object();
      state.labelRead = Object();
      state.titles = ForkTitleListing(
        nameOf: _collapseSeries ? _forkTileName : null,
      );
      state.request = null;
      state.orderedPage = 0;
      state.orderedTotal = 0;
      state.bucketTotal = null;
      state.readAgain = ForkReadAgain();
      state.serverBuckets = state.titledBuckets = const [];
      state.resetOffsets(0);
      if (_currentTab == 0) state.changeActive(null);
    }
    if (_sort == LibrarySort.random ||
        _filter == LibraryFilter.downloaded ||
        _filter == LibraryFilter.subscribed ||
        _hideEbookOnly ||
        _filter == LibraryFilter.narrator ||
        _filter == LibraryFilter.series ||
        lib.selectedLibraryId == ApiService.bookDockLibraryId ||
        lib.selectedLibraryId == BookOrbitApiService.dashboardLibraryId) {
      return;
    }
    if (state.request != null) return;
    final request = (
      library: lib.selectedLibraryId!,
      sort: sort,
      desc: desc,
      filter: filter,
      collapse: _collapseSeries,
    );
    state.request = request;
    unawaited(_forkReadJumpBuckets(state, api, request));
  }

  BookOrbitApiService? get _forkBooksApi {
    final api = context.read<AuthProvider>().apiService;
    return api is BookOrbitApiService ? api : null;
  }

  /// The library changed while the listing is open: finds its days again, and
  /// its labels.
  Future<void> _forkReadLabelsAgain(_ForkLibraryFastScroll state) async {
    final total = state.view.sparse.total;
    final request = state.request;
    final api = _forkBooksApi;
    if (request == null ||
        api == null ||
        state.bucketTotal == null ||
        state.bucketTotal == total ||
        !state.titles.settled ||
        !state.readAgain.start(total, state.clock.elapsed)) {
      return;
    }
    final version = state.bookVersion;
    bool left() => !mounted || !identical(state.bookVersion, version);
    try {
      final order = state.titles.order;
      if (order.days.isNotEmpty && order.total != total) {
        await state.titles.placeAgain(_ForkPageSource(api, request), order);
        if (left()) return;
      }
      await _forkReadJumpBuckets(state, api, request, again: true);
    } finally {
      // Tried again as the reader scrolls on.
      if (!left() && state.bucketTotal != total) {
        state.readAgain.failed(total, state.clock.elapsed);
      }
    }
  }

  /// Reads [request]'s labels and the days to list by title. [again] keeps the
  /// days the open listing already has.
  Future<void> _forkReadJumpBuckets(
    _ForkLibraryFastScroll state,
    BookOrbitApiService api,
    _ForkBooksRequest request, {
    bool again = false,
  }) async {
    final listing = state.bookKey;
    final read = state.labelRead = Object();
    final titles = state.titles;
    bool stale() =>
        !mounted ||
        !identical(state.labelRead, read) ||
        _forkFastKey(context.read<LibraryProvider>(), 0) != listing;
    Future<Map<String, dynamic>?> ask({
      int? fromYear,
      String? period,
      bool? collapse,
    }) => api.forkJumpBuckets(
      request.library,
      sort: request.sort,
      desc: request.desc,
      filter: request.filter,
      collapseSeries: collapse ?? request.collapse,
      fromYear: fromYear,
      period: period,
    );
    final watch = Stopwatch()..start();
    try {
      final result = await ask();
      if (result == null || stale()) return;
      final total = result['total'];
      if (total is! int || total <= 0) return;
      final held = again ? titles.order : ForkTitleOrder.none;
      if (held.days.isNotEmpty && held.total != total) return;
      final locale = Localizations.localeOf(context).toString();
      final buckets = forkJumpBucketsFromServer(result, locale: locale);
      state.bucketTotal = total;
      state.serverBuckets = state.titledBuckets = buckets;
      if (buckets.isNotEmpty) _forkFastRebuild();

      if (forkJumpDateField(request.sort, collapseSeries: request.collapse) ==
          null) {
        return;
      }
      var split = buckets;
      final fromYear = forkRecentFromYear(result, buckets);
      if (fromYear != null) {
        final recent = await ask(fromYear: fromYear);
        final recentTotal = recent?['total'];
        if (stale()) return;
        if (recent != null && recentTotal is int) {
          split = forkWithRecentMonths(
            years: buckets,
            total: total,
            recent: forkJumpBucketsFromServer(recent, locale: locale),
            recentTotal: recentTotal,
            fromYear: fromYear,
            newestFirst: request.desc == 1,
          );
        }
      }
      final byTitle = request.sort == 'addedAt';
      titles.from(byTitle ? forkTitleDaysFrom(split, total) : total);
      // With series collapsed, the days are found by their books and placed
      // among the tiles afterwards.
      final tiles = byTitle && request.collapse;
      final periods = [
        if (!tiles) ...forkFullMonths(split, total).take(2),
        // Every label names its month. A dozen is more years than a library is
        // likely to have been added over.
        ...forkWholeYears(split, total).take(12),
      ];
      final tileMonths = !tiles || again
          ? const <String>[]
          : {
              ...forkFullMonths(split, total),
              for (final day in forkBigDays(split, total))
                day.key.substring(0, 7),
            }.take(2).toList();
      final (answers, monthBooks) = await (
        Future.wait([for (final period in periods) ask(period: period)]),
        Future.wait([
          for (final month in tileMonths) ask(period: month, collapse: false),
        ]),
      ).wait;
      if (stale()) return;
      for (final (i, parts) in answers.indexed) {
        final partsTotal = parts?['total'];
        if (parts == null || partsTotal is! int) continue;
        split = forkWithParts(
          buckets: split,
          total: total,
          period: periods[i],
          parts: forkJumpBucketsFromServer(
            parts,
            locale: locale,
            yearLabels: false,
          ),
          partsTotal: partsTotal,
        );
      }
      var titled = split;
      if (byTitle) {
        final List<_ForkPlacedDay> found;
        if (again) {
          found = await Future.wait([
            for (final day in held.days) _forkDayLetters(api, request, day),
          ]);
        } else {
          final big = [
            if (!tiles) ...forkBigDays(split, total),
            for (final (i, answer) in monthBooks.indexed)
              if (answer?['total'] case final int booksTotal)
                ...forkBigDays(
                  forkJumpBucketsFromServer(answer!, locale: locale),
                  booksTotal,
                ).where((day) => day.key.startsWith(tileMonths[i])),
          ];
          found = (await Future.wait([
            for (final day in big) _forkPlaceDay(api, request, day, total),
          ])).nonNulls.toList()..sort((a, b) => a.day.index - b.day.index);
        }
        if (stale()) return;
        if (!again) {
          titles.settle(
            ForkTitleOrder(total: total, days: [for (final f in found) f.day]),
          );
        }
        for (final f in found) {
          final letters = f.letters;
          if (tiles) {
            titled = forkWithDay(
              titled,
              total,
              f.day,
              label: forkDayName(f.day.key, locale: locale),
            );
            unawaited(_forkNameTiles(state, api, request, f.day, stale));
          } else if (letters != null) {
            titled = forkWithLetters(
              titled,
              f.day,
              forkJumpBucketsFromServer(letters, locale: locale),
            );
          }
        }
      }
      if (identical(titled, buckets)) return;
      final shown = titled.take(60).map((b) => '${b.key}@${b.index}').join(' ');
      debugPrint(
        '[FastScroll] ${buckets.length} labels split into ${titled.length} '
        'in ${watch.elapsedMilliseconds}ms: $shown',
      );
      state.serverBuckets = split;
      state.titledBuckets = titled;
      _forkFastRebuild();
    } finally {
      if (!again) titles.settle(ForkTitleOrder.none);
    }
  }

  Future<_ForkPlacedDay> _forkDayLetters(
    BookOrbitApiService api,
    _ForkBooksRequest request,
    ForkTitleDay day,
  ) async => (
    day: day,
    letters: request.collapse
        ? null
        : await api.forkJumpBuckets(
            request.library,
            sort: 'media.metadata.title',
            filter: request.filter,
            added: (from: day.from, to: day.to),
          ),
  );

  /// [day] as the listing holds it: by books, or by tiles with series
  /// collapsed. Null when it can't be pinned down or is too small to matter.
  Future<_ForkPlacedDay?> _forkPlaceDay(
    BookOrbitApiService api,
    _ForkBooksRequest request,
    ForkDaySpan day,
    int total,
  ) async {
    final found = await api.forkTitleDay(
      request.library,
      day: day,
      filter: request.filter,
    );
    if (found == null || !request.collapse) return found;
    final placed = await api.forkCollapsedDay(
      request.library,
      day: found.day,
      total: total,
      newestFirst: request.desc == 1,
      filter: request.filter,
    );
    if (placed == null || placed.count < forkTitleDayBooks) return null;
    return (day: placed, letters: null);
  }

  /// A tile's name: the series, or the book where a one-book series shows as
  /// its book.
  String _forkTileName(Map<String, dynamic> item) {
    final shown = forkUncollapseSingles([item]).single;
    final series = shown['collapsedSeries'];
    if (series is Map) return '${series['name'] ?? ''}';
    final media = shown['media'];
    final meta = media is Map ? media['metadata'] : null;
    return meta is Map ? '${meta['title'] ?? ''}' : '';
  }

  /// Adds the letters of a collapsed [day] to its label, once its tiles are in.
  Future<void> _forkNameTiles(
    _ForkLibraryFastScroll state,
    BookOrbitApiService api,
    _ForkBooksRequest request,
    ForkTitleDay day,
    bool Function() stale,
  ) async {
    final rows = await state.titles.tilesOf(_ForkPageSource(api, request), day);
    if (rows == null || stale()) return;
    state.titledBuckets = forkWithLetters(
      state.titledBuckets,
      day,
      forkLetterBuckets(rows.map(_forkTileName)),
    );
    _forkFastRebuild();
  }

  _ForkLibraryPages _forkPages(ApiService api) => _ForkLibraryPages(this, api);

  List<Map<String, dynamic>> _forkVisibleBooks(LibraryProvider lib) {
    final ordered = forkUncollapseSingles(_items);
    final state = _forkFastLibraries[this];
    if (state == null) return ordered;
    _forkSyncSparse(state, lib);
    final sparse = state.view.sparse;
    if (!state.view.hasSparseGrid || !sparse.hasPages) return ordered;
    // Kept between rebuilds: a scroll rebuilds the screen far more often than a
    // page arrives.
    final key = (
      sparse.revision,
      _page,
      _items.length,
      _items.firstOrNull,
      _items.lastOrNull,
    );
    if (state.extrasKey != key) {
      state.extrasKey = key;
      state.extras = sparse.extras({
        for (final row in _items)
          if (row['id'] case final String id) id,
      });
    }
    final extras = forkUncollapseSingles(state.extras);
    return extras.isEmpty ? ordered : [...ordered, ...extras];
  }

  void _forkSyncSparse(_ForkLibraryFastScroll state, LibraryProvider lib) {
    final eligible = _forkFastEligible(lib);
    final canUse =
        eligible &&
        state.request != null &&
        state.bookKey == _forkFastKey(lib, 0) &&
        _page > 0 &&
        _items.isNotEmpty;
    ForkFastScroll.books[_scrollController] = eligible ? state.view : null;
    state.view.orderedCount = _items.length;
    state.view.sparseListing = canUse ? state.bookKey : null;
    if (!canUse) {
      if (state.view.sparse.total != 0) state.resetOffsets(0);
      return;
    }
    if (state.orderedTotal != _totalItems ||
        (state.orderedPage != _page &&
            state.view.sparse.total != _totalItems)) {
      state.orderedTotal = _totalItems;
      state.resetOffsets(_totalItems);
    }
    state.orderedPage = _page;
    unawaited(_forkReadLabelsAgain(state));
  }

  bool _forkSparseCurrent(_ForkLibraryFastScroll state) {
    if (!mounted ||
        _currentTab != 0 ||
        !_forkFastVisibleTab ||
        !state.view.hasSparseGrid ||
        forkOnlyPosition(_scrollController) == null ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    final lib = context.read<LibraryProvider>();
    return _forkFastEligible(lib) && _forkFastKey(lib, 0) == state.bookKey;
  }

  void _forkScheduleSparse(_ForkLibraryFastScroll state) {
    if (!mounted || state.pumpScheduled || state.view.moving.value) return;
    state.pumpScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      state.pumpScheduled = false;
      if (!_forkSparseCurrent(state) || state.view.moving.value) return;
      final request = state.request;
      final api = _forkBooksApi;
      if (request == null || api == null) return;
      final wanted = state.view.wanted.toSet();
      // The next page in order is the screen's own to load: asking for it here
      // as well fetched it twice and rebuilt the grid twice, mid-scroll.
      final next = _items.length;
      if (_hasMore && !_loadFailed) {
        final nextEnd = next + ForkSparsePages.pageSize;
        final near = wanted.any((i) => i >= next && i < nextEnd);
        wanted.removeWhere((i) => i < nextEnd);
        if (near && !_isLoadingPage) unawaited(_loadPage());
      }
      for (final page in state.view.sparse.pagesFor(wanted, _items.length)) {
        if (state.inFlight >= 2) break;
        unawaited(_forkLoadSparsePage(state, api, request, page));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _forkLoadSparsePage(
    _ForkLibraryFastScroll state,
    BookOrbitApiService api,
    _ForkBooksRequest request,
    int page,
  ) async {
    final offsets = state.offsetVersion;
    final sparse = state.view.sparse;
    sparse.markLoading(page);
    state.inFlight++;
    try {
      final result = await _forkPages(api).getLibraryItems(
        request.library,
        page: page,
        limit: ForkSparsePages.pageSize,
        sort: request.sort,
        desc: request.desc,
        filter: request.filter,
        collapseSeries: request.collapse,
      );
      if (!mounted ||
          !identical(offsets, state.offsetVersion) ||
          state.bookKey != _forkFastKey(context.read<LibraryProvider>(), 0)) {
        return;
      }
      final total = result?['total'];
      final rows = result?['results'];
      if (total is! int || total < 0 || rows is! List) {
        _forkRetrySparsePage(state, page);
        return;
      }
      final changedTotal = total != sparse.total;
      if (changedTotal) {
        // A change in the total invalidates earlier offsets and any older
        // requests still in flight. This response has the new offsets.
        state.resetOffsets(total);
      }
      final expected = min(
        ForkSparsePages.pageSize,
        total - page * ForkSparsePages.pageSize,
      );
      if (expected <= 0) {
        if (changedTotal) _forkFastRebuild();
        return;
      }
      if (rows.length != expected ||
          rows.any((row) => row is! Map<String, dynamic>)) {
        _forkRetrySparsePage(state, page);
        if (changedTotal) _forkFastRebuild();
        return;
      }
      final items = rows.cast<Map<String, dynamic>>();
      final lib = context.read<LibraryProvider>();
      for (final item in items) {
        final id = item['id'];
        if (id is! String) continue;
        final updated = item['updatedAt'];
        final media = item['media'];
        final cover = media is Map ? media['coverPath'] : null;
        if (updated is num) lib.registerUpdatedAt(id, updated.toInt());
        lib.registerHasCover(id, cover is String && cover.isNotEmpty);
      }
      sparse.put(page, items);
      state.retried.remove(page);
      _forkFastRebuild();
    } finally {
      state.inFlight--;
      if (mounted) _forkScheduleSparse(state);
    }
  }

  void _forkRetrySparsePage(_ForkLibraryFastScroll state, int page) {
    state.view.sparse.markFailed(page);
    if (!state.retried.add(page)) {
      state.exhausted.add(page);
      return;
    }
    state.retries[page] = Timer(const Duration(seconds: 2), () {
      state.retries.remove(page);
      state.view.sparse.clearFailed(page);
      _forkScheduleSparse(state);
    });
  }

  ScrollController get _forkFastController => switch (_currentTab) {
    1 => _seriesScrollController,
    2 => _authorsScrollController,
    _ => _scrollController,
  };

  bool _forkLibraryScroll(ScrollNotification notification) {
    forkLibraryScrollTick(notification);
    final state = _forkFastLibraries[this];
    if (state == null ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical ||
        !_forkFastVisibleTab) {
      return false;
    }
    if (notification is ScrollUpdateNotification && _currentTab == 0) {
      for (final page in state.exhausted) {
        state.view.sparse.clearFailed(page);
        state.retried.remove(page);
      }
      state.exhausted.clear();
      if (state.view.hasSparseGrid) {
        _forkScheduleSparse(state);
        unawaited(_forkReadLabelsAgain(state));
      }
    }
    if (state.view.dragging) return true;
    if (state.view.noteScroll(notification)) {
      state.fillWanted = true;
      _forkScheduleFill(state);
    }
    return false;
  }

  Widget _forkFastScroller(LibraryProvider lib) {
    if (!_forkFastEligible(lib) || !_forkFastVisibleTab) {
      _forkFastLibraries[this]?.changeActive(null);
      return const SizedBox.shrink();
    }
    final state = _forkFastState();
    final tab = _currentTab;
    final active = _forkFastKey(lib, tab);
    state.changeActive(active);
    if (tab == 0) _forkSyncSparse(state, lib);
    final sparse = tab == 0 && state.view.hasSparseGrid;
    final ordered = _forkOrderedTab(tab);
    if (tab == 2 && ordered.more) {
      state.expectedAuthors = ordered.total;
    }
    if (state.fillWanted) _forkScheduleFill(state);
    if (!sparse) _forkCacheMemoryBuckets(state, lib, tab, ordered);
    final total = sparse ? state.view.sparse.total : ordered.items.length;
    final controller = _forkFastController;
    return Positioned(
      key: ValueKey(active),
      right: 0,
      width: 220,
      top: 136,
      bottom: libraryGridBottomPadding(context),
      child: ForkFastScroller(
        state: state.view,
        controller: controller,
        total: total,
        buckets: sparse
            ? state.labels(total)
            : state.memoryBuckets,
        onDragEnd: () {
          _forkScheduleSparse(state);
          final position = forkOnlyPosition(controller);
          if (position != null && position.pixels <= 0) resetReveal();
        },
      ),
    );
  }

  _ForkOrderedTab _forkOrderedTab(int tab) => switch (tab) {
    1 => (
      items: _seriesItems,
      loading: _isLoadingSeriesPage,
      more: _hasMoreSeries,
      failed: false,
      total: _totalSeries,
      page: _seriesPage,
      load: _loadSeriesPage,
    ),
    2 => (
      items: _authors,
      loading: _isLoadingAuthors,
      more: _hasMoreAuthors,
      failed: false,
      total: _totalAuthors,
      page: _authorsPage,
      load: _loadAuthors,
    ),
    _ => (
      items: _items,
      loading: _isLoadingPage,
      more: _hasMore,
      failed: _loadFailed,
      total: _totalItems,
      page: _page,
      load: _loadPage,
    ),
  };

  bool _forkFillCurrent(
    _ForkLibraryFastScroll state,
    Object key,
    Object version,
    int tab,
  ) =>
      mounted &&
      identical(state.activeVersion, version) &&
      _currentTab == tab &&
      state.active == key &&
      _forkFastVisibleTab &&
      _forkFastEligible(context.read<LibraryProvider>()) &&
      _forkFastKey(context.read<LibraryProvider>(), tab) == key &&
      (tab != 0 || !state.view.hasSparseGrid);

  void _forkScheduleFill(_ForkLibraryFastScroll state) {
    final key = state.active;
    final tab = _currentTab;
    final version = state.activeVersion;
    if (key == null ||
        state.fillStarted ||
        !_forkFillCurrent(state, key, version, tab))
      return;
    final ordered = _forkOrderedTab(tab);
    if (ordered.loading || !ordered.more || ordered.failed) return;
    state.fillStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_forkFillCurrent(state, key, version, tab))
        unawaited(_forkFill(state, key, version, tab));
    });
  }

  Future<void> _forkFill(
    _ForkLibraryFastScroll state,
    Object key,
    Object version,
    int tab,
  ) async {
    const limit = _ForkLibraryFastScroll.fillLimit;
    final end = await forkFillInOrder(
      current: () => _forkFillCurrent(state, key, version, tab),
      look: () {
        final now = _forkOrderedTab(tab);
        return (
          loading: now.loading,
          done:
              !now.more ||
              now.total > limit ||
              now.items.length >= limit ||
              (tab == 1 &&
                  _seriesFilter != SeriesFilter.none &&
                  now.page * 100 >= limit),
          page: now.page,
        );
      },
      load: () => _forkOrderedTab(tab).load(),
      frame: () => WidgetsBinding.instance.endOfFrame,
    );
    if (!identical(state.activeVersion, version)) return;
    if (end == ForkFillEnd.waiting || end == ForkFillEnd.failed) {
      state.fillStarted = false;
    }
    // The next scroll tries a failed page again, not the next rebuild.
    if (end == ForkFillEnd.failed) state.fillWanted = false;
  }

  void _forkCacheMemoryBuckets(
    _ForkLibraryFastScroll state,
    LibraryProvider lib,
    int tab,
    _ForkOrderedTab ordered,
  ) {
    final active = state.active;
    final items = ordered.items;
    if (ordered.loading ||
        ordered.more ||
        ordered.failed ||
        items.isEmpty ||
        (tab == 2 && items.length < state.expectedAuthors)) {
      state.memoryVersion = null;
      state.memoryBuckets = const [];
      return;
    }
    final locale = Localizations.localeOf(context).toString();
    final version = (
      active,
      locale,
      items.length,
      ordered.page,
      items.first,
      items.last,
    );
    if (state.memoryVersion == version) return;
    state.memoryVersion = version;
    state.memoryBuckets = const [];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || state.memoryVersion != version || state.active != active)
        return;
      final buckets = _forkMemoryBuckets(lib, tab, items, locale);
      if (buckets.isEmpty) return;
      state.memoryBuckets = buckets;
      _forkFastRebuild();
    });
  }

  List<ForkJumpBucket> _forkMemoryBuckets(
    LibraryProvider lib,
    int tab,
    List<Map<String, dynamic>> items,
    String locale,
  ) {
    String text(Map item, String key) => item[key]?.toString() ?? '';
    String bookText(Map item, String key) {
      final media = item['media'];
      final meta = media is Map ? media['metadata'] : null;
      return meta is Map ? text(meta, key) : '';
    }

    int? progressAt(Map item, String key) {
      final id = item['id'];
      if (id is! String) return null;
      final value = lib.getProgressData(id)?[key];
      return value is num && value > 0 ? value.toInt() : null;
    }

    List<ForkJumpBucket> dates(String key) => forkDateBuckets(
      items.map((item) {
        final value = forkItemNumber(item, key).toInt();
        return value == 0 ? null : value;
      }),
      locale: locale,
    );

    final sort = switch (tab) {
      1 => _seriesSort,
      2 => _authorSort,
      _ => _sort,
    };
    return switch (sort) {
      LibrarySort.alphabetical => forkLetterBuckets(
        tab == 0
            ? items.map((item) => bookText(item, 'title'))
            : items.map((item) => text(item, 'name')),
      ),
      LibrarySort.authorName => forkLetterBuckets(
        items.map((item) => bookText(item, 'authorNameLF')),
      ),
      LibrarySort.authorFirstLast => forkLetterBuckets(
        items.map((item) => bookText(item, 'authorName')),
      ),
      LibrarySort.publishedYear => forkYearBuckets(
        items.map((item) => forkItemNumber(item, 'publishedYear').toInt()),
        locale: locale,
      ),
      LibrarySort.recentlyAdded ||
      LibrarySort.lastBookAdded => dates('addedAt'),
      LibrarySort.lastBookUpdated ||
      LibrarySort.lastUpdated => dates('updatedAt'),
      // The offline sorter orders by completion percentage.
      LibrarySort.progress when !lib.isOffline => forkDateBuckets(
        items.map((item) => progressAt(item, 'lastUpdate')),
        locale: locale,
      ),
      LibrarySort.dateStarted => forkDateBuckets(
        items.map((item) => progressAt(item, 'startedAt')),
        locale: locale,
      ),
      LibrarySort.dateFinished => forkDateBuckets(
        items.map((item) => progressAt(item, 'finishedAt')),
        locale: locale,
      ),
      _ => const [],
    };
  }
}

typedef _ForkOrderedTab = ({
  List<Map<String, dynamic>> items,
  bool loading,
  bool more,
  bool failed,
  int total,
  int page,
  Future<void> Function() load,
});

typedef _ForkPlacedDay = ({ForkTitleDay day, Map<String, dynamic>? letters});

/// The Library's pages, with the days that hold an import listed by title.
class _ForkLibraryPages {
  final LibraryScreenState screen;
  final ApiService api;
  const _ForkLibraryPages(this.screen, this.api);

  Future<Map<String, dynamic>?> getLibraryItems(
    String library, {
    required int page,
    required int limit,
    required String sort,
    required int desc,
    String? filter,
    required bool collapseSeries,
  }) {
    final api = this.api;
    final state = _forkFastLibraries[screen];
    final request = (
      library: library,
      sort: sort,
      desc: desc,
      filter: filter,
      collapse: collapseSeries,
    );
    if (api is BookOrbitApiService &&
        sort == 'addedAt' &&
        state?.request == request) {
      return state!.titles.page(
        _ForkPageSource(api, request),
        page: page,
        limit: limit,
      );
    }
    return api.getLibraryItems(
      library,
      page: page,
      limit: limit,
      sort: sort,
      desc: desc,
      filter: filter,
      collapseSeries: collapseSeries,
    );
  }
}

/// A listing's rows from BookOrbit, through whichever client is signed in now.
class _ForkPageSource implements ForkTitleSource {
  final BookOrbitApiService api;
  final _ForkBooksRequest request;
  const _ForkPageSource(this.api, this.request);

  @override
  Future<Map<String, dynamic>?> listing(int page, int limit) =>
      api.getLibraryItems(
        request.library,
        page: page,
        limit: limit,
        sort: request.sort,
        desc: request.desc,
        filter: request.filter,
        collapseSeries: request.collapse,
      );

  @override
  Future<ForkDayRows?> dayBooks(ForkTitleDay day, int offset, int count) =>
      api.forkDayBooks(
        request.library,
        day: day,
        offset: offset,
        count: count,
        filter: request.filter,
      );

  @override
  Future<ForkTitleOrder?> placeAgain(List<ForkTitleDay> days) async {
    final now = await api.forkJumpBuckets(
      request.library,
      sort: request.sort,
      desc: request.desc,
      filter: request.filter,
      collapseSeries: request.collapse,
    );
    final total = now?['total'];
    if (total is! int) return null;
    final moved = await Future.wait([
      for (final day in days)
        api.forkMovedDay(
          request.library,
          day: day,
          total: total,
          collapseSeries: request.collapse,
          newestFirst: request.desc == 1,
          filter: request.filter,
        ),
    ]);
    if (moved.contains(null)) return null;
    debugPrint('[FastScroll] library changed, now $total');
    return ForkTitleOrder(
      total: total,
      days: [
        for (final day in moved)
          if (day!.count > 0) day,
      ],
    );
  }
}
