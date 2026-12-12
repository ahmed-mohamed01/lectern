part of '../app_shell.dart';

// Fork: phones have no Absorbing tab. `ForkMiniPlayer`, a card above the
// nav bar, opens the full player, which grows out of it and shrinks back
// into it. Everything that used to switch to the Absorbing tab opens the
// player instead. The Absorbing page itself (`AbsorbingScreen`) is
// untouched upstream code; it is only built, out of sight, to show its
// queue sheet. Desktop keeps the tab. See FORK_NOTES.md, "Hidden upstream
// UI", for what to watch in upstream syncs.

/// Whether the shell hides the Absorbing tab behind the mini player.
bool get _forkPlayerTab => !AppPlatform.lacksPhonePlugins;

/// The mini player (one shell at a time).
final _forkMiniPlayerKey = GlobalKey();

/// Set while a swipe up on the card hands over to the player: where the
/// swipe left the morph and its speed, for the route it opens.
(double, double)? _forkOpenAt;

/// The book or episode last moved to the front of the Absorbing list.
String? _forkFrontKey;

extension _ForkPlayerTab on _AppShellState {
  /// The phone nav bar with `ForkMiniPlayer` on top of it. The pair is the
  /// Scaffold's bottom bar, so pages (and their floating switchers) end
  /// above the card. Both slide away and back whole on scroll
  /// (`ForkBottomLayers`), the card over the bar.
  Widget _forkWithMiniPlayer(Widget nav) {
    if (!_forkPlayerTab) return nav;
    return ForkPillWatch(
      floating: _floatingNav,
      // Shows the bar, and has it follow Home's or Library's scrolling again.
      onGone: () => _syncNavBarListener(_currentIndex),
      child: ForkBottomLayers(
        // Expressive's floating pill shrinks in place instead of sliding away;
        // the card still slides away, under it.
        shown: _floatingNav ? kAlwaysCompleteAnimation : _navBarAnimController,
        cardShown: _floatingNav ? _navBarAnimController : null,
        // Settings and Customize home are no place for the player: it folds
        // away there, as hidden, without counting as dismissed.
        card: ListenableBuilder(
          listenable: ForkHomeEdit.instance,
          builder: (_, card) => ForkMiniPlayer(
            key: _forkMiniPlayerKey,
            away:
                _currentIndex == 4 ||
                (_currentIndex == 0 && ForkHomeEdit.instance.editing),
            frontItem: _frontAbsorbingItem,
            onOpen: () => unawaited(_forkOpenPlayer()),
            onPlayPause: () => _runNavHoldAction('playPause'),
            canOpen: () =>
                !_expandedIsOpen &&
                _navBarAnimController.value >= 0.99 &&
                !PlayerSettings.einkMode,
            onOpenAt: (at, velocity) {
              _forkOpenAt = (at, velocity);
              unawaited(_forkOpenPlayer());
              _forkOpenAt = null;
            },
          ),
        ),

        nav: nav,
      ),
    );
  }

  /// The card the player morphs from, while it is on screen.
  ForkPlayerAnchor? _forkMiniPlayerAnchor() {
    if (!_forkPlayerTab || _navBarAnimController.value < 0.99) return null;
    return forkMiniPlayerAnchor(_forkMiniPlayerKey);
  }

  /// The player's route: from the mini player, with the queue in More.
  PageRoute<void> _forkPlayerRoute(Map<String, dynamic> item) {
    // Opening the player brings back a swiped-away mini player, for it to
    // close into.
    ForkMiniPlayer.show();
    // And one scrolled away, under the floating pill.
    if (_floatingNav) _navBarAnimController.value = 1;
    return ForkExpandedCardRoute(
      collapseFrom: _forkPlayerTab ? _forkMiniPlayerAnchor : null,
      openAt: _forkOpenAt?.$1,
      openVelocity: _forkOpenAt?.$2 ?? 0,
      // Opaque, so the mini player doesn't show through the morph.
      child: Builder(
        builder: (context) => Material(
          color: Theme.of(context).colorScheme.surface,
          // When playback moves to another book or episode, the player
          // swaps to it in place rather than closing.
          child: ForkFollowPlayback(
            playback: _player,
            playingKey: () => _player.hasBook
                ? forkItemKey(_player.currentItemId, _player.currentEpisodeId)
                : null,
            item: item,
            playing: _forkPlayingItem,
            builder: (item) => AbsorbingCard(
              // Keyed by episode only: another book goes through the card's
              // own didUpdateWidget, keeping its settings and old cover until
              // the new one is ready; another episode needs a fresh card.
              key: ValueKey<String?>(
                (item['recentEpisode'] as Map<String, dynamic>?)?['id']
                    as String?,
              ),
              item: item,
              player: _player,
              presentation: AbsorbingCardPresentation.fullScreen,
              onManageQueue: _forkPlayerTab ? _forkOpenQueueManager : null,
            ),
          ),
        ),
      ),
    );
  }

  /// The loaded book or episode as the player shows it, looked up the way
  /// `_openExpandedPlayer` does: the library's entry, or one made from the
  /// player's details.
  Map<String, dynamic>? _forkPlayingItem() {
    final itemId = _player.currentItemId;
    if (!mounted || itemId == null) return null;
    final lib = context.read<LibraryProvider>();
    Map<String, dynamic>? found;
    for (final section in lib.personalizedSections) {
      for (final e in (section['entities'] as List<dynamic>? ?? [])) {
        if (e is Map<String, dynamic> && e['id'] == itemId) {
          found = e;
          break;
        }
      }
      if (found != null) break;
    }
    final item = <String, dynamic>{
      ...?found,
      if (found == null) ...{
        'id': itemId,
        'libraryId': _player.currentLibraryId,
        'media': {
          'metadata': {
            'title': _player.currentTitle ?? 'Unknown',
            'authorName': _player.currentAuthor ?? '',
          },
          'duration': _player.totalDuration,
          'chapters': _player.chapters,
        },
      },
    };
    if (_player.currentEpisodeId != null) {
      item['recentEpisode'] = {
        'id': _player.currentEpisodeId,
        'title': _player.currentEpisodeTitle ?? _player.currentTitle,
        'duration': _player.totalDuration,
      };
    }
    return item;
  }

  /// Opens the full player: the loaded book's or, with nothing loaded, the
  /// front Absorbing card's, ready to resume.
  ///
  /// [waitForBook] is for upstream's "go to Absorbing" callers, which mostly
  /// start playback right after: the player opens once that book has loaded,
  /// so it never shows the old book and then swaps. When nothing starts
  /// within a moment it opens on the loaded book, and with none loaded it
  /// opens nothing (a caller like adding an account starts no playback).
  Future<void> _forkOpenPlayer({bool waitForBook = false}) async {
    if (!mounted || _expandedIsOpen) return;
    final castItem = _forkCastItem();
    if (castItem != null) {
      // Casting stops the local player; the card and the player follow the
      // cast. Upstream's own switch to Absorbing when a cast starts only
      // keeps it in front, as the Absorbing page did.
      final key = castItem.remove('_forkKey') as String;
      context.read<LibraryProvider>().moveAbsorbingToFront(key);
      // Only the cast starting (upstream's `_onCastChanged`, which runs
      // before it records the cast) keeps it in front without opening;
      // the rest, like a bookmark of the cast book, open the player.
      if (waitForBook && !_wasCasting) return;
      return _forkPushPlayer(castItem);
    }
    if (waitForBook) {
      await _forkPlaybackSettled();
      if (!mounted || _expandedIsOpen || !_player.hasBook) return;
      await _openExpandedPlayer();
      return;
    }
    if (_player.hasBook) {
      await _openExpandedPlayer();
      return;
    }
    final front = _frontAbsorbingItem();
    if (front == null) {
      showOverlayToast(
        context,
        AppLocalizations.of(context)!.navHoldNothingPlaying,
        icon: Icons.play_disabled_rounded,
      );
      return;
    }
    await _forkPushPlayer(front);
  }

  Future<void> _forkPushPlayer(Map<String, dynamic> item) async {
    _expandedIsOpen = true;
    _syncPlayerOnScreen();
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push(_forkPlayerRoute(item));
    _expandedIsOpen = false;
    _syncPlayerOnScreen();
  }

  /// The item being cast, as the Absorbing list holds it or made from the
  /// cast's own details, with its list key under `_forkKey`; null when not
  /// casting.
  Map<String, dynamic>? _forkCastItem() {
    final id = _cast.castingItemId;
    if (!_cast.holdsCast || id == null) return null;
    final ep = _cast.castingEpisodeId;
    final key = ep != null ? '$id-$ep' : id;
    final cached = context.read<LibraryProvider>().absorbingItemCache[key];
    return {
      ...?cached,
      if (cached == null) ...{
        'id': id,
        'media': {
          'metadata': {
            'title': _cast.castingTitle ?? '',
            'authorName': _cast.castingAuthor ?? '',
          },
          'duration': _cast.castingDuration,
        },
        if (ep != null)
          'recentEpisode': {
            'id': ep,
            'title': _cast.castingTitle,
            'duration': _cast.castingDuration,
          },
      },
      '_forkKey': key,
    };
  }

  /// Waits for playback a caller is starting: until a new book starts
  /// loading (the player then opens on it, its play button spinning while
  /// it loads), or play resumes, or 400 ms pass with nothing starting.
  Future<void> _forkPlaybackSettled() async {
    final startItem = _player.currentItemId;
    final wasPlaying = _player.isPlaying;
    final settled = Completer<void>();
    void onChange() {
      final started =
          _player.currentItemId != startItem ||
          (_player.isLoadingNewItem && _player.hasBook) ||
          (_player.isPlaying && !wasPlaying);
      if (started && !settled.isCompleted) settled.complete();
    }

    _player.addListener(onChange);
    final grace = Timer(const Duration(milliseconds: 400), () {
      if (!settled.isCompleted) settled.complete();
    });
    await settled.future.timeout(const Duration(seconds: 8), onTimeout: () {});
    grace.cancel();
    _player.removeListener(onChange);
  }

  /// Keeps the book just loaded at the front of the Absorbing list, as the
  /// Absorbing page did while it was showing; the mini player falls back to
  /// that front item when nothing is loaded.
  void _forkKeepPlayingInFront() {
    final id = _player.currentItemId;
    if (id == null || !_player.hasBook) return;
    final ep = _player.currentEpisodeId;
    final key = ep != null ? '$id-$ep' : id;
    // Called on every player change; acts when the book or the episode
    // changed (another episode of the same show keeps the item id).
    if (key == _forkFrontKey) return;
    _forkFrontKey = key;
    context.read<LibraryProvider>().moveAbsorbingToFront(key);
  }

  /// Opens the queue sheet. It lives on the Absorbing page, which phones
  /// don't show, so the page is built out of sight first when it isn't yet.
  void _forkOpenQueueManager() {
    if (AbsorbingScreen.openQueueManager(context)) return;
    // ignore: invalid_use_of_protected_member
    setState(() => _ensurePageBuilt(2));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AbsorbingScreen.openQueueManager(context);
    });
  }
}

const bool _kForkShellLayout = true;
