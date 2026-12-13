part of '../library_screen.dart';

const bool _kForkLibraryLayout = true;

// Room under the request lists for the floating pills, as Stats keeps.
const double _kForkRequestsPillRoom = 84;

extension _ForkLibraryWatchlist on LibraryScreenState {
  void _applyWatchlistSort() {
    _loadGeneration++;
    // ignore: invalid_use_of_protected_member
    setState(() {
      _sort = WatchlistSortChoice.librarySort;
      _sortAsc = WatchlistSortChoice.asc;
      _items.clear();
      _page = 0;
      _hasMore = true;
      _isLoadingPage = false;
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _loadPage();
  }

  // After a View or Cover change: the loaded cards in their new cover shape,
  // in place. Nothing is fetched, so this works offline too.
  void _applyWatchlistLook() {
    restampWatchlistCovers(_items);
    // ignore: invalid_use_of_protected_member
    setState(() {});
  }

  // After a Watchlist write: the cards already loaded, read again and swapped
  // in without leaving the user's place.
  Future<void> _refreshWatchlistInPlace() async {
    final lib = context.read<LibraryProvider>();
    final api = context.read<AuthProvider>().apiService;
    final gen = _loadGeneration;
    final count = max(_loadedCount, 20);
    if (_isLoadingPage || api == null || lib.selectedLibraryId == null) return;
    final head = await watchlistReleasesHead(api, lib, lib.selectedLibraryId!, count);
    if (!mounted || head == null || gen != _loadGeneration || _isLoadingPage) return;
    // ignore: invalid_use_of_protected_member
    setState(() {
      _items..clear()..addAll(head.items);
      _totalItems = head.total;
      _loadedCount = head.items.length;
      _page = max(_page, 1);
      _hasMore = head.items.length == count && count < head.total;
    });
  }

  /// The podcast Shows / Episodes switcher beside Expressive's floating
  /// tab pill: frosted and marked like the book tabs' switcher, in place of
  /// upstream's `_buildPodcastViewPill` look. Taps as upstream's do.
  Widget _forkPodcastViewPill(List<String> labels) {
    final cs = Theme.of(context).colorScheme;
    return ForkFrostedPill(
      padding: const EdgeInsets.all(5),
      child: ForkSlidingSwitcher(
        index: _podcastView,
        children: List.generate(labels.length, (i) {
          final active = _podcastView == i;
          final ink = ForkSlidingSwitcher.inkOf(cs, active);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              ForkHaptics.tap();
              if (!active) {
                // ignore: invalid_use_of_protected_member
                setState(() => _podcastView = i);
                PlayerSettings.setPodcastView(i);
              } else if (i == 0) {
                _showSortFilterSheet(context, cs, Theme.of(context).textTheme);
              }
            },
            child: Padding(
              padding: ForkSlidingSwitcher.tabPadding,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    labels[i],
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: ink,
                    ),
                  ),
                  if (active && i == 0) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.sort_rounded, size: 14, color: ink),
                  ],
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  /// One tab of the Library's rows round its [label]. Beside Expressive's
  /// floating tab pill the row's sliding highlight marks the picked one;
  /// otherwise it pops like upstream's pills when Material Expressive is on.
  Widget _forkTabLook(ColorScheme cs, {required bool active, required Widget label}) =>
      NativeTabBar.floatingPill
          ? Padding(padding: ForkSlidingSwitcher.tabPadding, child: label)
          : ExpressivePop(
              active: active,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeInOut,
                padding: EdgeInsets.symmetric(horizontal: active ? 14 : 12, vertical: 8),
                decoration: BoxDecoration(
                  color: active ? cs.primary.withValues(alpha: Tints.soft) : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: label,
              ),
            );

  /// The colour of a tab's label and icon in either look.
  Color _forkTabInk(ColorScheme cs, bool active) => active && !NativeTabBar.floatingPill
      ? cs.primary
      : ForkSlidingSwitcher.inkOf(cs, active);

  /// The podcast manage button in the glass of the Shows / Episodes pill it
  /// sits beside, and as tall.
  Widget _forkManageLook(ColorScheme cs) => ForkFrostedPill(
    padding: const EdgeInsets.all(13),
    child: Icon(Icons.settings_rounded, size: 18, color: cs.onSurfaceVariant),
  );

  Widget _forkTabPillRow(ColorScheme cs, List<String> labels) {
    if (_forkRequestsOn) return _forkRequestPillRow(cs);
    final watchPills = WatchlistInfo.pills(context.read<LibraryProvider>().selectedLibraryId);
    bool isActive(int j) {
      final when = watchPills?[j].when;
      return _currentTab == (watchPills?[j].tab ?? j) && (when == null || when == WatchlistReleaseFilter.when);
    }
    final tabs = List.generate(watchPills?.length ?? labels.length, (j) {
                    final i = watchPills?[j].tab ?? j;
                    final when = watchPills?[j].when;
                    final active = isActive(j);
                    final ink = _forkTabInk(cs, active);
                    final label = Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              watchPills?[j].label ?? labels[i],
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: ink,
                              ),
                            ),
                            if (active && (watchPills == null || when != null)) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.sort_rounded,
                                size: 14,
                                color: ink,
                              ),
                            ],
                          ],
                        );
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        ForkHaptics.tap();
                        if (active) {
                          _showSortFilterSheet(
                            context,
                            cs,
                            Theme.of(context).textTheme,
                          );
                        } else {
                          // Recent and Upcoming are the one releases tab, shown
                          // two ways.
                          final reload = when != null && when != WatchlistReleaseFilter.when;
                          if (when != null) WatchlistReleaseFilter.when = when;
                          // At once: the pages are an IndexedStack, so the
                          // controller's own 300 ms would only hold them back.
                          if (_currentTab != i) _tabController?.animateTo(i, duration: Duration.zero);
                          if (reload) _applyWatchlistSort();
                        }
                      },
                      child: _forkTabLook(cs, active: active, label: label),
                    );
                  });
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: NativeTabBar.floatingPill
          ? ForkSlidingSwitcher(
              key: ValueKey(watchPills == null ? 'books' : 'watchlist'),
              index: Iterable<int>.generate(tabs.length).firstWhere(isActive, orElse: () => -1),
              children: tabs,
            )
          : Row(mainAxisSize: MainAxisSize.min, children: tabs),
    );
  }

  // The Requests pills, drawn as the library's are, with their totals.
  Widget _forkRequestPillRow(ColorScheme cs) {
    final req = ForkRequestsLibrary.instance;
    final tabs = [
          for (final p in req.pills)
            Builder(key: ValueKey(p.tab), builder: (context) {
              final active = req.tab == p.tab;
              final ink = _forkTabInk(cs, active);
              final label = Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(
                        p.label,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                          color: ink,
                        ),
                      ),
                      if (p.count != null) ...[
                        const SizedBox(width: 5),
                        Text(
                          '${p.count}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: ink.withValues(alpha: 0.75),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                      // Tapped again, the shown pill opens its settings.
                      if (active) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.sort_rounded, size: 14, color: ink),
                      ],
                    ]);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  ForkHaptics.tap();
                  req.selectTab(p.tab);
                },
                child: _forkTabLook(cs, active: active, label: label),
              );
            }),
    ];
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: NativeTabBar.floatingPill
          ? ForkSlidingSwitcher(
              key: const ValueKey('requests'),
              index: req.pills.indexWhere((p) => p.tab == req.tab),
              children: tabs,
            )
          : Row(mainAxisSize: MainAxisSize.min, children: tabs),
    );
  }
}

/// Fork: Book requests in the Library. The real library stays selected
/// underneath; picking any library, or another account, leaves them.
mixin _ForkRequestsMode on State<LibraryScreen> {
  LibraryProvider? _forkReqLib;
  String? _forkReqLibId;

  @override
  void initState() {
    super.initState();
    ForkRequestsLibrary.instance.addListener(_forkRequestsChanged);
    final lib = context.read<LibraryProvider>();
    _forkReqLib = lib;
    _forkReqLibId = lib.selectedLibraryId;
    lib.addListener(_forkLibraryMaybeChanged);
  }

  @override
  void dispose() {
    ForkRequestsLibrary.instance.removeListener(_forkRequestsChanged);
    _forkReqLib?.removeListener(_forkLibraryMaybeChanged);
    super.dispose();
  }

  void _forkRequestsChanged() {
    if (mounted) setState(() {});
  }

  void _forkLibraryMaybeChanged() {
    final id = _forkReqLib?.selectedLibraryId;
    if (id == _forkReqLibId) return;
    _forkReqLibId = id;
    ForkRequestsLibrary.instance.close();
  }

  /// Whether the Library shows Book requests in place of its library.
  bool get _forkRequestsOn {
    final auth = context.read<AuthProvider>();
    return auth.apiService is BookOrbitApiService &&
        ForkRequestsLibrary.instance.showsFor(ForkRequestsLibrary.accountOf(auth.serverUrl, auth.userId));
  }
}

/// Fork: shows Book requests on the Library for [serverUrl] and [userId]'s
/// account; `forkOpenRequestsInLibrary` (shell_account.dart) calls it.
void forkRequestsOpen(String? serverUrl, String? userId, {String query = '', bool openList = false}) =>
    ForkRequestsLibrary.instance.open(
      account: ForkRequestsLibrary.accountOf(serverUrl, userId),
      query: query,
      openList: openList,
    );

/// Fork: leaves Book requests for the library underneath.
void forkRequestsClose() => ForkRequestsLibrary.instance.close();

extension ForkRequestsInLibrary on LibraryScreenState {
  /// Leaves a library search for the requests (its text, if any, went to
  /// the request search) and brings the pills back.
  void forkShowRequests() {
    if (_isInSearchMode) {
      _searchController.clear();
      _onSearchChanged('');
    }
    _focusNode.unfocus();
    _revealDriver.resetToShown();
  }

  /// The Library's body while it shows Book requests: its header with the
  /// picker pill naming them, then the request view the pills pick.
  Widget _forkRequestsBody(ColorScheme cs) {
    final l = AppLocalizations.of(context)!;
    final lib = context.watch<LibraryProvider>();
    final auth = context.read<AuthProvider>();
    final api = auth.apiService!;
    final req = ForkRequestsLibrary.instance;
    final desktop = isDesktopWorkspace(context);
    final account = req.account;
    return Column(
      children: [
        AbsorbPageHeader(
          title: l.libraryTitle,
          showBranding: !desktop,
          // As the library header's: going offline stops a stream.
          trailing: OfflineStatusIcon(
            onTapWhenOnline: () {
              lib.setManualOffline(true);
              final dl = DownloadService();
              final player = AudioPlayerService();
              final itemId = player.currentItemId;
              final epId = player.currentEpisodeId;
              final dlKey = epId != null && itemId != null ? '$itemId-$epId' : itemId;
              if (dlKey == null || !dl.isDownloaded(dlKey)) player.stop();
            },
          ),
          actions: [
            GestureDetector(
              onTap: () => showLibraryPickerSheet(context, lib),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: cs.onSurface.withValues(alpha: 0.08)),
                ),
                child: SizedBox(
                  height: 20,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.playlist_add_rounded, size: 18, color: cs.onSurfaceVariant),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: Text(
                          l.breqTitle,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.unfold_more_rounded, size: 18, color: cs.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
            ),
            // The library header's row height, so the title sits as it does there.
            const SizedBox(height: 48),
          ],
        ),
        if (desktop)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Align(alignment: Alignment.centerLeft, child: _buildFloatingTabBar(cs, floating: false)),
          ),
        Expanded(
          child: ForkRequestsView(
            key: ValueKey('fork-requests-$account'),
            api: api,
            account: account,
            tab: req.tab,
            query: req.query,
            queryGen: req.queryGen,
            sheetGen: req.sheetGen,
            onTotals: (t) => req.setTotals(account, t),
            bottomInset: desktop ? 0 : _kForkRequestsPillRoom + forkCardRoom(context) + forkTabsRoom(context),
            onAccess: (a) => req.setCanManage(account, a.canManage),
          ),
        ),
      ],
    );
  }
}

// Each Library screen's book totals and loaded-books count.
final _forkBookTotals = Expando<ForkBookTotals>();

/// The Books tab's count in books while series are collapsed, where upstream
/// shows the tile count. See `services/fork/library_book_count.dart`.
extension _ForkLibraryBookCount on LibraryScreenState {
  // The listing a book total belongs to, or null where upstream's count
  // stands: Audiobookshelf, series not collapsed, offline, podcasts, the Book
  // Dock and Watchlist, and listings narrowed on the phone after loading.
  String? _forkBookCountListing(LibraryProvider lib) {
    final id = lib.selectedLibraryId;
    if (!ServerBackend.active.isBookOrbit || !_collapseSeries || id == null) return null;
    if (lib.isOffline || lib.isPodcastLibrary) return null;
    if (id == ApiService.bookDockLibraryId || id == ApiService.watchlistLibraryId) return null;
    if (_hideEbookOnly || _filter == LibraryFilter.downloaded || _filter == LibraryFilter.subscribed) return null;
    final filter = buildLibraryFilterQuery(
      _filter,
      genre: _genreFilter,
      tag: _tagFilter,
      filterValue: _filterValue,
      missingMetadata: _missingMetadataFilter,
    );
    return '$id|$filter';
  }

  /// Asks the server how many books the listing holds as its first page
  /// loads: one item of the same listing with series not collapsed, whose
  /// total is the books. A failed ask leaves the count as it was.
  void _forkAskBookTotal(LibraryProvider lib, ApiService api, String? filter, String sort, int desc) {
    _forkConfigureFastBooks(lib, api, filter, sort, desc);
    _forkRestartSeries(offline: false);
    // Once per listing, not per page scrolled.
    if (_items.isEmpty) lib.forkRefreshSnapshot();
    final listing = _forkBookCountListing(lib);
    final id = lib.selectedLibraryId;
    if (listing == null || id == null || _items.isNotEmpty) return;
    (_forkBookTotals[this] ??= ForkBookTotals()).refresh(listing, () async {
      final total = (await api.getLibraryItems(id, limit: 1, filter: filter))?['total'];
      return total is int ? total : null;
    }).then((changed) {
      // ignore: invalid_use_of_protected_member
      if (changed && mounted) setState(() {});
    });
  }

  /// The count in books, or null to keep upstream's text.
  String? _forkBooksCountText(AppLocalizations l, LibraryProvider lib) {
    final listing = _forkBookCountListing(lib);
    if (listing == null) return null;
    final totals = _forkBookTotals[this] ??= ForkBookTotals();
    final count = forkCollapsedBookCount(
      bookTotal: totals[listing],
      tileTotal: _totalItems,
      loadedBooks: totals.loadedBooks(_items, _loadGeneration),
      hasMore: _hasMore,
    );
    return count == null ? null : l.libraryBooksCount(count.loaded, count.total);
  }
}

extension _ForkBatchDelete on LibraryScreenState {
  bool _forkCanDeleteSelected(
    AuthProvider auth,
    LibraryProvider library,
    List<Map<String, dynamic>> selectable,
  ) => auth.forkCanDeleteIn(library.libraries, [
    for (final book in selectable)
      if (_selectedItemIds.contains(book['id'])) book['libraryId'],
  ]);
}

// Offline, the Library tab shows the library as last saved
// (`LibraryProvider.forkCachedItems`), books not on the phone dimmed by the
// tiles, rather than the downloads alone. Read from disk on each offline load
// and dropped with the grid, so nothing extra stays in memory.
final Expando<bool> _forkSnapshotMissed = Expando<bool>();

/// True while the Series tab holds the saved series (offline), so a flip back
/// online, or into offline from a paged online list, starts it over.
final Expando<bool> _forkSeriesFromSnapshot = Expando<bool>();

/// Counts offline series reads; a newer one, or a flip back online, makes
/// an older answer moot.
final Expando<int> _forkSeriesRead = Expando<int>();

/// True while an offline series read is under way.
final Expando<bool> _forkSeriesReading = Expando<bool>();

extension _ForkOfflineSnapshot on LibraryScreenState {
  /// True when it took the load over. With no saved list (or a filter it
  /// can't apply offline) upstream's downloads view runs.
  bool _forkOfflineFromSnapshot(LibraryProvider lib) {
    // Audiobookshelf, desktop and web: upstream's offline view, untouched.
    if (!lib.forkSnapshotOn) return false;
    if (_forkSnapshotMissed[this] == true) {
      _forkSnapshotMissed[this] = null;
      return false;
    }
    _forkRestartSeries(offline: true);
    if (lib.isPodcastLibrary ||
        (_filter != LibraryFilter.none &&
            _filter != LibraryFilter.downloaded)) {
      return false;
    }
    final gen = _loadGeneration;
    // With no saved list, or one that can't be read, upstream's downloads
    // view takes over rather than leaving the grid loading.
    void fallBack() {
      if (!mounted || gen != _loadGeneration) return;
      _forkSnapshotMissed[this] = true;
      _loadOfflinePage(lib);
    }

    lib
        .forkCachedItems()
        .then((saved) async {
      if (!mounted || gen != _loadGeneration) return;
      if (saved == null || saved.isEmpty) return fallBack();
      final onPhone = _forkOnPhone(lib);
      final extras = onPhone.isEmpty
          ? const <Map<String, dynamic>>[]
          : await compute(_forkParseOnPhone, onPhone);
      if (!mounted || gen != _loadGeneration) return;
      final dl = DownloadService();
      final all = forkWithMissing(saved, extras);
      final items = all.where((r) {
        final id = r['id'] as String? ?? '';
        if (id.isEmpty) return false;
        if (_filter == LibraryFilter.downloaded &&
            !dl.isDownloaded(id) &&
            dl.keptEbook(id) == null) {
          return false;
        }
        if (_hideEbookOnly && PlayerSettings.isEbookOnly(r)) return false;
        return true;
      }).toList();
      _forkSortOffline(items, lib);
      // ignore: invalid_use_of_protected_member
      setState(() {
        _items
          ..clear()
          ..addAll(items);
        _totalItems = items.length;
        _hasMore = false;
        _isLoadingPage = false;
      });
    })
        .catchError((Object e) {
          debugPrint('[Snapshot] offline library failed: $e');
          fallBack();
        });
    return true;
  }

  /// This library's downloads and kept ebooks, for books the saved list
  /// doesn't hold yet (added and downloaded since), as
  /// [forkOnPhoneEntries] takes them.
  List<Map<String, String?>> _forkOnPhone(LibraryProvider lib) {
    final selectedId = lib.selectedLibraryId;
    final dl = DownloadService();
    return [
      for (final d in [...dl.downloadedItems, ...dl.keptEbooks])
        // Older downloads have no library: a book's id is the short kind,
        // as upstream's offline list tells them apart.
        if (d.libraryId == selectedId ||
            ((d.libraryId ?? '').isEmpty && d.itemId.length <= 36))
          {
            'id': d.itemId,
            'session': d.sessionData,
            'title': d.title,
            'author': d.author,
          },
    ];
  }

  /// Clears the Series tab when what it holds came from the other side of
  /// an offline flip (the saved list while [offline] is false, a paged
  /// online list while it is true), so it loads again from the right source.
  /// Called on every grid reload: offline from `_forkOfflineFromSnapshot`,
  /// online from `_forkAskBookTotal`.
  void _forkRestartSeries({required bool offline}) {
    // An offline read still under way counts as held: back online it must
    // not leave the tab loading.
    final held =
        _forkSeriesFromSnapshot[this] == true ||
        _forkSeriesReading[this] == true;
    if (held == offline) return;
    if (offline) {
      if (_seriesItems.isEmpty) return;
      // Swapped for the saved list once it is read; with none saved, the
      // series loaded online stay, as upstream keeps them.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final lib = context.read<LibraryProvider>();
        if (lib.isOffline && !_isLoadingSeriesPage) {
          // ignore: invalid_use_of_protected_member
          setState(() => _isLoadingSeriesPage = true);
          _forkOfflineSeries(lib);
        }
      });
      return;
    }
    _forkSeriesFromSnapshot[this] = null;
    _forkSeriesReading[this] = null;
    _forkSeriesRead[this] = (_forkSeriesRead[this] ?? 0) + 1;
    // ignore: invalid_use_of_protected_member
    setState(() {
      _seriesItems.clear();
      _seriesPage = 0;
      _hasMoreSeries = true;
      _totalSeries = 0;
      _isLoadingSeriesPage = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _seriesItems.isEmpty) _loadSeriesPage();
    });
  }

  /// The offline order for the current sort, as the server's online.
  void _forkSortOffline(List<Map<String, dynamic>> items, LibraryProvider lib) {
    num progress(Map<String, dynamic> r) =>
        lib.getProgress(r['id'] as String? ?? '');
    num progressAt(Map<String, dynamic> r, String key) {
      final v = lib.getProgressData(r['id'] as String? ?? '')?[key];
      return v is num ? v : 0;
    }

    final (key, ForkItemNumber? number) = switch (_sort) {
      LibrarySort.alphabetical => ('title', null),
      LibrarySort.authorName => ('authorNameLF', null),
      LibrarySort.authorFirstLast => ('authorName', null),
      LibrarySort.publishedYear => ('publishedYear', null),
      LibrarySort.duration ||
      LibrarySort.totalDuration ||
      LibrarySort.seriesTotalDuration => ('duration', null),
      LibrarySort.lastUpdated ||
      LibrarySort.lastBookUpdated => ('updatedAt', null),
      LibrarySort.fileSize => ('size', null),
      LibrarySort.fileCreated => ('birthtimeMs', null),
      LibrarySort.lastModified => ('mtimeMs', null),
      LibrarySort.progress => ('progress', progress),
      LibrarySort.dateStarted => (
        'startedAt',
        (r) => progressAt(r, 'startedAt'),
      ),
      LibrarySort.dateFinished => (
        'finishedAt',
        (r) => progressAt(r, 'finishedAt'),
      ),
      _ => ('addedAt', null),
    };
    if (_sort == LibrarySort.random) {
      items.shuffle(Random(_randomSeed));
      return;
    }
    forkSortItems(items, key: key, ascending: _sortAsc, number: number);
  }

  /// Offline series from the saved list, filtered as online.
  Future<void> _forkOfflineSeries(LibraryProvider lib) async {
    // Already the whole saved list: a scroll at its end asks again, which
    // would read and decode the file each time. A refresh or a new sort or
    // filter sets `_hasMoreSeries` and so reloads.
    if (_forkSeriesFromSnapshot[this] == true && !_hasMoreSeries) {
      // ignore: invalid_use_of_protected_member
      setState(() => _isLoadingSeriesPage = false);
      return;
    }
    final libraryId = lib.selectedLibraryId;
    final read = (_forkSeriesRead[this] ?? 0) + 1;
    _forkSeriesRead[this] = read;
    _forkSeriesReading[this] = true;
    final saved = await lib.forkCachedSeries();
    // A newer read or a flip back online took over the tab.
    if (!mounted || _forkSeriesRead[this] != read) return;
    _forkSeriesReading[this] = null;
    // Another library or back online meanwhile, or nothing saved: this
    // answer is not wanted, and what the tab holds stays.
    if (lib.selectedLibraryId != libraryId || !lib.isOffline || saved == null) {
      final none = saved == null && lib.isOffline;
      // Nothing saved still came from offline, so back online the tab
      // loads again instead of staying empty or cut short.
      if (none) _forkSeriesFromSnapshot[this] = true;
      // ignore: invalid_use_of_protected_member
      setState(() {
        _isLoadingSeriesPage = false;
        if (none) _hasMoreSeries = false;
      });
      return;
    }
    final series = saved
        .where((s) => _seriesMatchesFilter(s, _seriesFilter, lib))
        .toList();
    forkSortSeries(
      series,
      byAdded: _seriesSort == LibrarySort.recentlyAdded,
      ascending: _seriesSortAsc,
    );
    _forkSeriesFromSnapshot[this] = true;
    // ignore: invalid_use_of_protected_member
    setState(() {
      _seriesItems
        ..clear()
        ..addAll(series);
      _totalSeries = _seriesItems.length;
      _hasMoreSeries = false;
      _isLoadingSeriesPage = false;
    });
  }
}

List<Map<String, dynamic>> _forkParseOnPhone(List<Map<String, String?>> l) =>
    forkOnPhoneEntries(l, ForkLibrarySnapshot.strip);
