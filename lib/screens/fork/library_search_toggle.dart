part of '../library_screen.dart';

/// Fork: on phones the Library's search box sits behind a header icon until
/// it is opened or holds a query, so the grid starts a row (64 dp) higher.
/// It slides open and shut with the header, and folds away again once it is
/// empty and unfocused: a tap anywhere else, back, or a query cleared while
/// the keyboard was already down. The desktop workspace
/// keeps the box. Mixed into `LibraryScreenState`.
mixin _ForkSearchToggle on State<LibraryScreen>, TickerProvider {
  // The screen's search focus and text, and whether a query is in, handed
  // over in initState so upstream's members need no override markers.
  late FocusNode _forkFocus;
  late Listenable _forkSearchText;
  late bool Function() _forkSearching;

  /// Whether the box is meant to be open, ahead of its animation.
  bool _forkSearchOpen = false;

  /// 0 folded away, 1 open. Only the header listens to it.
  late final AnimationController _forkSearchAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  static const double _rowHeight = 64;

  /// How open the search row is, a query or the desktop holding it open.
  double _forkSearchT(bool desktop) => desktop || _forkSearching()
      ? 1
      : Curves.easeOutCubic.transform(_forkSearchAnim.value);

  /// Whether the header builds the search box row at all.
  bool _forkSearchShown(bool desktop) => _forkSearchT(desktop) > 0;

  /// What the header loses with the search row (partly) folded away.
  double _forkSearchRowSaving(bool desktop) =>
      _rowHeight * (1 - _forkSearchT(desktop));

  /// Rebuilds only the header sliver while the row opens or shuts.
  Widget _forkAnimatedHeader(Widget Function() header) =>
      AnimatedBuilder(animation: _forkSearchAnim, builder: (_, __) => header());

  /// The search row, clipped to its share of the height and fading with it.
  Widget _forkSearchRow(bool desktop, Widget row) {
    final t = _forkSearchT(desktop);
    if (t >= 1) return row;
    return ClipRect(
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: t,
        child: Opacity(opacity: t, child: row),
      ),
    );
  }

  void _forkInitSearchToggle(
    FocusNode focus,
    Listenable text,
    bool Function() searching,
  ) {
    _forkFocus = focus;
    _forkSearchText = text;
    _forkSearching = searching;
    focus.addListener(_forkMaybeFold);
    text.addListener(_forkMaybeFold);
  }

  void _forkDisposeSearchToggle() {
    (this as LibraryScreenState)._forkDisposeFastScroll();
    _forkFocus.removeListener(_forkMaybeFold);
    _forkSearchText.removeListener(_forkMaybeFold);
    _forkSearchAnim.dispose();
  }

  /// Opens the search box and focuses it once it is in the tree.
  void _forkOpenSearch() {
    if (!mounted) return;
    // The search box lives in the library's header, which Book requests hide.
    ForkRequestsLibrary.instance.close();
    if (!_forkSearchOpen) {
      // The header's icon swaps for the box; the rest follows the animation.
      setState(() => _forkSearchOpen = true);
      _forkSearchAnim.forward();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _forkFocus.requestFocus();
    });
  }

  /// On phones a tap outside an empty box closes it; with a query in,
  /// upstream's behaviour stands. Desktop keeps Flutter's own handling.
  TapRegionCallback? _forkSearchTapOutside(bool desktop) {
    if (desktop) return null;
    return (_) {
      if (!_forkSearching()) _forkFocus.unfocus();
    };
  }

  /// Folds the box away again once it is unfocused with nothing typed.
  void _forkMaybeFold() {
    if (!mounted || _forkFocus.hasFocus || !_forkSearchOpen) return;
    if (_forkSearching()) return;
    setState(() => _forkSearchOpen = false);
    _forkSearchAnim.reverse();
  }

  /// The header's search icon, while the box is closed or closing.
  Widget? _forkSearchButton(bool desktop, String tooltip) {
    if (desktop || _forkSearchOpen || _forkSearching()) return null;
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: _forkOpenSearch,
        icon: const Icon(Icons.search_rounded),
      ),
    );
  }
}

/// Fork: shows the Watchlist's Recent releases, as its Recent pill does;
/// `forkOpenWatchlistReleases` (shell_account.dart) calls it for a release
/// notification. Here because this part already reaches the screen's state.
extension ForkWatchlistReleases on LibraryScreenState {
  void forkShowWatchlistReleases() {
    final reload = WatchlistReleaseFilter.when != WatchlistWhen.outNow;
    WatchlistReleaseFilter.when = WatchlistWhen.outNow;
    if (_currentTab != 0) _tabController?.animateTo(0);
    if (reload) _applyWatchlistSort();
  }
}
