part of '../ebook_reader_view.dart';

/// The fork's page turns, font faces, settings load and highlights in place
/// of upstream's (each upstream method calls its fork copy on its first line).
bool get _forkReader => true;

/// Whether page turns run right to left, so taps, swipes and arrow keys
/// mirror: the book (or the reader's choice) is right to left and pages turn
/// sideways. Scroll mode moves down the page, and sentence and word modes
/// step through text with their own unmirrored swipes, so neither mirrors.
bool readerTurnsMirrored({
  required bool rtl,
  required bool scroll,
  required bool focusView,
}) => rtl && !scroll && !focusView;

/// The finger turning the page, from the moment it lands.
final _forkSwipes = Expando<ForkSwipeTurn>();

/// Each reader's page pictures, freed once none of its fields hold them.
final _forkPictures = Expando<ForkPagePictures<ui.Image>>();

/// The last turn left the page at [from] with a picture of the page it
/// landed on ([here]) in hand: the page before, kept or just pictured, for a
/// turn back, or the next page pictured ahead, for a turn forward. A turn
/// back also leaves [left], the page it left, which is now the next page.
///
/// The next turn and the next picturing use them instead of picturing the
/// page again. Right after a turn the web view is still drawing, so a
/// picture taken then often came back black, and the turn went without its
/// animation; and turning back, three pictures in a row held up a quick
/// fourth turn.
typedef _ForkLanding = ({
  ui.Image here,
  ui.Image? left,
  String from,
  int looks,
  int moves,
});
final _forkLandings = Expando<_ForkLanding>();

/// Reader methods the fork adds, kept out of upstream's file so its merges
/// stay small. Page turns, publisher styling, font faces and narration.
extension _ForkReaderAdditions on EbookReaderViewState {
  // Fork: a word on, or back; past either end of the sentence it carries
  // into the next (or the last word of the one before).
  void _wordStep(bool forward, {bool byUser = true}) {
    if (!_word.on || _sentenceSection < 0 || _sentencesLoading) return;
    final words = _currentWords;
    final at = _word.index.clamp(0, max(0, words.length - 1)).toInt();
    if (forward ? at + 1 < words.length : at > 0) {
      _sentenceDir = forward ? 1 : -1;
      _forkSetState(() => _word.index = at + (forward ? 1 : -1));
      if (byUser) _userMoved('word');
      _armSentenceAuto();
      return;
    }
    _sentenceStep(forward, byUser: byUser);
  }

  Future<String> _readerFontFaceCss() async {
    try {
      return await ReaderFontService().fontFaceCss(_font);
    } catch (error) {
      debugPrint('[EbookReader] Could not load reader font: $error');
      return '';
    }
  }

  Map<String, Object?>? get _publisherStyleValues => _publisherStyling.values(
    fontFamily: _font.family.isEmpty ? null : readerFontCssFamily(_font),
    lineHeight: _lineHeight,
    paragraphSpacing: _paragraphSpacing,
    verticalMargin: _marginV,
    typography: {
      ..._readerTypography(),
      if (_indent >= 0) 'text-indent': '${_indent}em',
    },
  );

  Future<void> _updatePublisherStyling(bool enabled) =>
      _publisherStyling.change(enabled, () async {
        if (_autoScroll) await _toggleAutoScroll();
        if (!mounted) return false;
        if (_readAlongOn) _stopReadAlong();
        _forkSetState(() {
          _initialCfi = _publisherStyling.anchorForReload(
            _currentCfi ?? _initialCfi,
            waitingForProgress: _pendingPercentJump != null,
          );
          _settleJumpCfi = null;
          if (_pendingPercentJump != null) _firstShownCfi = null;
          _clearSelection();
          _curlShotCfi = null;
          _remountViewer();
        });
        return true;
      });

  void _remountViewer() {
    _locationsReady = false;
    _chapterPage = 0;
    _chapterPageTotal = 0;
    _viewerKey++;
    _didLoadRescue = false;
    _didInitViewer = false;
  }

  /// What a move to a new page updates around the page: progress, the
  /// bookmark, highlights, and the saved spot.
  void _settleRelocation(EpubLocation value) {
    if (!mounted) return;
    _publisherStyling.relocated(value.startCfi, value.endCfi);
    if (_autoScroll || _readAlongOn) _publisherStyling.clearAnchor();
    if (_focusView && _sentenceSection < 0 && !_sentencesLoading) {
      unawaited(_startSentenceMode());
    }
    _queueCurlShot();
    _updateBookmarkState();
    _repaintHighlightMarks();
    // The start page shown while waiting to jump to another app's
    // saved percentage isn't the reader's spot - don't save it.
    // Turning off it (or a find / read along move) drops the jump.
    if (_pendingPercentJump != null) {
      if (value.startCfi == _firstShownCfi) return;
      _pendingPercentJump = null;
    }
    if (_locationsReady) {
      // Trust the percentage only once epub.js has built its
      // location index. Before that it reports a bogus spine
      // estimate that jumps around (e.g. 75% then 25%) — pushing
      // it would corrupt the server's percent and could even mark
      // the book finished (isFinished = progress >= 1.0).
      _forkSetState(() => _progress = value.progress);
      _syncProgress(_publisherStyling.anchor ?? value.startCfi, value.progress);
    } else {
      // Still save the fresh position, but keep the last-known-good
      // percentage so the stored progress never regresses.
      _syncProgress(_publisherStyling.anchor ?? value.startCfi, _progress);
    }
  }

  /// Saves where a turn still in play moved the page, without the rest of
  /// what settling it does.
  void _saveHeldRelocation() {
    final value = _relocatedInTurn;
    if (value == null || !mounted) return;
    _publisherStyling.relocated(value.startCfi, value.endCfi);
    if (_pendingPercentJump != null && value.startCfi == _firstShownCfi) return;
    _syncProgress(
      _publisherStyling.anchor ?? value.startCfi,
      _locationsReady ? value.progress : _progress,
    );
  }

  /// Turns the live page under a curl and, once it has landed and drawn,
  /// lets it show past the curl.
  /// [leaving] is the picture of the page turned away from, kept for a turn
  /// back to it.
  Future<void> _turnUnderLiveCurl(
    EpubController c,
    bool forward,
    int run, {
    required Duration wait,
    ui.Image? leaving,
  }) async {
    final landed = _curlLanded = Completer<bool>();
    forward ? c.next() : c.prev();
    final moved = await landed.future.timeout(wait, onTimeout: () => false);
    if (identical(_curlLanded, landed)) _curlLanded = null;
    if (run != _curlRun) return;
    final cfi = _currentCfi;
    // Let the page that landed draw before it shows.
    await WidgetsBinding.instance.endOfFrame;
    if (run != _curlRun) return;
    if (moved && forward && leaving != null && cfi != null) {
      _shotBefore.remove(cfi);
      _shotBefore[cfi] = leaving;
      while (_shotBefore.length > 3) {
        _shotBefore.remove(_shotBefore.keys.first);
      }
    }
    _curl.revealUnder();
  }

  /// Going back to a page already pictured: the curl is up with that picture,
  /// so the live page turns back behind it while the curl plays.
  Future<void> _turnBehindKept(EpubController c, int run) async {
    await WidgetsBinding.instance.endOfFrame;
    if (run != _curlRun) return;
    _curlTurning = _turnUnderCover(c, false, run);
  }

  /// True when a picture of a page came out all but black. A dark page is
  /// mostly black anyway, so there it must be black through and through: a
  /// page with any text on it never is, and laid over the page, a blank
  /// picture hid the text for a fifth of a second.
  Future<bool> _pictureIsBlank(Uint8List bytes) async {
    if (!mounted) return false;
    final darkPage = _resolvePalette(context).bgColor.computeLuminance() < 0.02;
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 24);
    final small = (await codec.getNextFrame()).image;
    codec.dispose();
    final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    final total = small.width * small.height;
    small.dispose();
    if (data == null || total == 0) return false;
    var black = 0;
    for (var i = 0; i < total; i++) {
      final o = i * 4;
      if (data.getUint8(o) + data.getUint8(o + 1) + data.getUint8(o + 2) < 30)
        black++;
    }
    return black > total * (darkPage ? 0.99 : 0.9);
  }

  /// Pictures the page after this one without turning to it: with the page
  /// covered by [cover], a picture of itself, the next page is shown for a
  /// moment, pictured, and the page put back. Nothing changes on screen.
  /// [back] pictures the page before instead, for a turn back.
  Future<void> _pictureNextPage(
    String cfi,
    ui.Image cover,
    int looks, {
    bool back = false,
  }) async {
    final wc = _epubController?.webViewController;
    if (wc == null) return;
    _curl.show(cover);
    var peeked = false;
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _curling || _currentCfi != cfi) return;
      final moves = _relocations;
      peeked =
          await wc.evaluateJavascript(
            source: back ? 'absorbPeekPrev()' : 'absorbPeekNext()',
          ) ==
          true;
      if (!peeked || !mounted) return;
      // Let the next page paint before it is pictured.
      await WidgetsBinding.instance.endOfFrame;
      await Future.delayed(const Duration(milliseconds: 40));
      if (!mounted) return;
      final next = await _pictureOfPage();
      // A turn has started: put the page back now rather than keep it
      // waiting on the check below.
      if (_curling) return;
      // Kept only if the page stayed a page ahead the whole time: a jump, a
      // resize or a look change meanwhile makes it a picture of something
      // else.
      final held =
          await wc.evaluateJavascript(source: 'absorbPeekHeld()') == true;
      if (next != null &&
          held &&
          _currentCfi == cfi &&
          moves == _relocations &&
          looks == _shotLooks) {
        if (back) {
          _shotBefore.remove(cfi);
          _shotBefore[cfi] = next;
          while (_shotBefore.length > 3) {
            _shotBefore.remove(_shotBefore.keys.first);
          }
        } else {
          _nextShot = next;
          _nextShotCfi = cfi;
        }
      }
    } catch (e) {
      debugPrint('[PageCurl] could not picture the next page: $e');
    } finally {
      if (peeked) {
        try {
          await wc.evaluateJavascript(source: 'absorbPeekBack()');
          // The cover stays until the page is back.
          await WidgetsBinding.instance.endOfFrame;
          await Future.delayed(const Duration(milliseconds: 40));
        } catch (_) {}
      }
      if (mounted && !_curling) _curl.hide();
    }
  }

  /// Puts the narration script in the page. Fork: with where its sentences
  /// sit, for a book following a timing index.
  Future<void> _narrationInstall() async {
    final wc = _epubController?.webViewController;
    if (wc == null) return;
    await forkNarrationInstall(
      (s) => wc.evaluateJavascript(source: s),
      _narrationBootstrapSource(),
      _narration,
    );
  }

  /// Fork: the page isn't the text this book's timing index was made from.
  /// The book is followed by transcribing from here on, as one with no index.
  void _narrationDrop() {
    if (_narration == null || !mounted) return;
    debugPrint(
      '[ReadAlong] ${widget.itemId}: this page is not the text its timing index was made from',
    );
    final following = _narrationReadAlong;
    if (following) _stopReadAlong();
    _forkSetState(() {
      _narration = null;
      if (following) _readAlongOn = false;
    });
    if (following) unawaited(_toggleReadAlong());
  }

  Future<void> _forkLoadSettings() async {
    await _publisherStyling.load();
    await _loadReaderAppearance();
    if (AppPlatform.isTv) {
      const fontSizeKey = EbookReaderViewState._kFontSize;
      final bookFontSize = _bookAppearance[fontSizeKey];
      if ((bookFontSize is! num || !bookFontSize.isFinite) &&
          await ScopedPrefs.getInt(fontSizeKey) == null) {
        _fontSize = 26;
      }
      // Scrolling flickers on TV and drawn turns strain its graphics.
      _scroll = false;
      if (kDrawnTurnStyles.contains(_turnStyle)) _turnStyle = 'slide';
    }
    // Resolve saved BookOrbit font IDs before the initial theme is built.
    try {
      await ReaderFontService().load();
    } catch (error) {
      debugPrint('[EbookReader] Could not read cached fonts: $error');
    }
    final prefs = await SharedPreferences.getInstance();
    _controlsHideAfter = prefs.getInt(EbookReaderViewState._kControlsHide) ?? 5;
    _tapZones = await ReaderTapZones.load();
    _pinTop = await ScopedPrefs.getBool(EbookReaderViewState._kPinTop) ?? false;
    await _word.load();
    await ForkReadAlongStyle.load();
    final barProgress = await ScopedPrefs.getString(
      EbookReaderViewState._kTopBarProgress,
    );
    if (barProgress == 'chapter' || barProgress == 'both')
      _topBarProgress = barProgress!;
    _keepAwake =
        await ScopedPrefs.getBool(EbookReaderViewState._kKeepAwake) ?? true;
    _barAction =
        await ScopedPrefs.getString(EbookReaderViewState._kBarAction) ??
        'speed';
    if (mounted) _syncScreenWake();
    _volumeNavMode = await PlayerSettings.getEreaderVolumeNav();
    _volumeNavWhilePlaying =
        await PlayerSettings.getEreaderVolumeNavWhilePlaying();
    _translateWith = await PlayerSettings.getEreaderTranslateWith();
    _translators = await TranslateService.available();
    _autoScrollWpm = (await PlayerSettings.getEreaderAutoScrollWpm())
        .clamp(
          EbookReaderViewState._autoScrollMin,
          EbookReaderViewState._autoScrollMax,
        )
        .toDouble();
    if (mounted) _forkSetState(() {});
  }

  /// Turns the page the way the reader has chosen. The slide plays inside
  /// the page itself; the curl is drawn here, over pictures of the page.
  /// [fresh] pictures the page as it is right now rather than trusting the
  /// one taken when it came up (read along recolors it as it goes).
  Future<void> _forkTurnPage(bool forward, {bool fresh = false}) async {
    final c = _epubController;
    if (c == null) return;
    if (_curlOn && _curling && _curlDragForward == null && !_curlDragReady) {
      // Quick taps each get their own turn: this one hurries along, and the
      // next plays right after it rather than jumping the page.
      if (_pendingTurns.length < 3) _pendingTurns.add(forward);
      if (!fresh) _forkBookEnd.ownTurnWaits = true;
      _curl.hurry();
      return;
    }
    // Turns that waited come back as fresh, as the narration's own do.
    final own = !fresh || _forkBookEnd.ownTurnWaits;
    if (_pendingTurns.isEmpty) _forkBookEnd.ownTurnWaits = false;
    if (_forkBookEnd.takes(forward)) {
      return _forkEndTurn(forward, auto: !own && (_readAlongOn || _forkTtsActive));
    }
    if (!_curlOn || _curling) {
      // A turn in the middle of a drag stops it and turns at once.
      if (_curling) _stopCurl();
      _forkLandings[this] = null;
      forward ? c.next() : c.prev();
      return;
    }
    final run = ++_curlRun;
    _curling = true;
    try {
      await _peeking;
      if (run != _curlRun) return;
      final landed = _forkLandedShot;
      _forkLandings[this] = null;
      final shot =
          (fresh ? null : _readyCurlShot ?? landed) ?? await _pictureOfPage();
      if (run != _curlRun) return;
      if (shot == null) {
        forward ? c.next() : c.prev();
        return;
      }
      final origin = _turnOrigin(forward);
      // A turn asked for fresh (read along, with its highlight just moved)
      // doesn't use a picture of the next page taken before.
      final next = forward && !fresh ? _readyNextShot : null;
      if (next != null) {
        // The next page is pictured already: it shows past the turning page
        // from the start, and the live page turns under them both.
        _curl.show(shot, under: next, origin: origin, grabY: origin.dy);
        await WidgetsBinding.instance.endOfFrame;
        if (run != _curlRun) return;
        _forkNoteTurn(next, _currentCfi);
        _curlTurning = _turnUnderLiveCurl(
          c,
          true,
          run,
          wait: const Duration(milliseconds: 700),
          leaving: shot,
        );
        await _settleCurl(away: true);
        await _curlTurning;
      } else if (forward || _revealsUnder) {
        final curl = _rolls;
        _curl.show(shot, origin: origin, grabY: origin.dy, blankUnder: curl);
        final w = _curl.size.width;
        if (curl) {
          // The page underneath takes a fifth of a second or so to turn, and
          // until it has only plain paper can show past the turning page. So
          // the page only stirs while it does, showing next to none of it,
          // and turns over at speed once the next page is there to see.
          _curl.follow(Offset(w * 0.97, origin.dy));
          _curl.creep(
            Offset(w * 0.9, origin.dy),
            const Duration(milliseconds: 300),
          );
        }
        await WidgetsBinding.instance.endOfFrame;
        if (run != _curlRun) return;
        await _turnUnderLiveCurl(
          c,
          forward,
          run,
          wait: const Duration(milliseconds: 350),
          leaving: shot,
        );
        if (run != _curlRun) return;
        await _settleCurl(away: true);
      } else {
        final from = _currentCfi;
        final kept = _shotBefore[_currentCfi];
        if (kept == null) {
          // The page before has to be turned to and pictured first.
          _curl.show(shot);
          _curl.stirBack();
        }
        final prev =
            kept ??
            await _turnUnderCurl(c, forward: false, cover: shot, run: run);
        if (prev == null || run != _curlRun) return;
        _forkNoteBackTurn(prev, shot, from);
        _curl.show(
          prev,
          under: shot,
          away: 1,
          origin: origin,
          grabY: origin.dy,
        );
        if (kept != null) await _turnBehindKept(c, run);
        if (run != _curlRun) return;
        await _settleCurl(away: false, laying: true);
        await _curlTurning;
      }
    } finally {
      if (run == _curlRun) _endCurl();
    }
  }

  /// Pictures the page once it has settled, so the next curl starts at once.
  void _forkQueueCurlShot() {
    _forkQueueClosePicture();
    // Picturing the pages around this one lays it over the finished page.
    if (!_curlOn || _forkBookEnd.shown) return;
    _curlShotTimer?.cancel();
    // After a turn its picture of the page landed on is reused, so only the
    // page ahead is left to picture: start it at once, as the next swipe is
    // often under way before 300 ms are up, and then waits on it.
    final soon = _forkLandings[this] != null;
    final after = soon
        ? const Duration(milliseconds: 60)
        : _forkPictureAfter(const Duration(milliseconds: 300));
    _curlShotTimer = Timer(after, () async {
      // Closed: dispose cancelled the timer, so nothing may arm it again.
      if (!mounted) return;
      // One picturing at a time: while the next page is pictured, the page
      // is a page ahead, and a picture taken then would be of that page.
      if (_shooting) {
        _queueCurlShot();
        return;
      }
      if (!mounted || _curling || !_curlOn || _forkBookEnd.shown) return;
      _shooting = true;
      final opening = _forkClose.opening;
      _forkClose.pictured = _forkClose.settled;
      try {
        final cfi = _currentCfi;
        final looks = _shotLooks;
        final landed = _forkLandedShot;
        final left = landed == null ? null : _forkLandings[this]?.left;
        _forkLandings[this] = null;
        final shot = landed ?? await _pictureOfPage();
        if (shot == null ||
            !mounted ||
            _curling ||
            _currentCfi != cfi ||
            looks != _shotLooks)
          return;
        _curlShot = shot;
        _curlShotCfi = cfi;
        if (left != null) {
          _nextShot = left;
          _nextShotCfi = cfi;
        }
        if (opening) {
          // Picturing holds up the main thread, so the pages either side
          // wait for the opening screen to fade.
          await Future<void>.delayed(const Duration(milliseconds: 250));
          if (!mounted || _currentCfi != cfi || looks != _shotLooks) return;
        }
        if (_picturesAhead &&
            cfi != null &&
            !_curling &&
            _nextShotCfi != cfi) {
          final peek = _peeking = _pictureNextPage(cfi, shot, looks);
          await peek;
          if (identical(_peeking, peek)) _peeking = null;
        }
        // A turn back shows the page before at once too, rather than
        // turning to it and picturing it while the finger waits.
        if (_picturesAhead &&
            cfi != null &&
            !_curling &&
            _currentCfi == cfi &&
            looks == _shotLooks &&
            _shotBefore[cfi] == null) {
          final peek = _peeking = _pictureNextPage(
            cfi,
            shot,
            looks,
            back: true,
          );
          await peek;
          if (identical(_peeking, peek)) _peeking = null;
        }
      } finally {
        _shooting = false;
      }
    });
  }

  Future<void> _forkStartCurlDrag(bool forward, Offset start) async {
    final c = _epubController;
    if (c == null) return;
    if (_forkBookEnd.takes(forward)) return _forkEndDrag(forward, start);
    final run = ++_curlRun;
    _curling = true;
    _curlDragReady = false;
    await _peeking;
    if (run != _curlRun) return;
    final landed = _forkLandedShot;
    _forkLandings[this] = null;
    final shot = _readyCurlShot ?? landed ?? await _pictureOfPage();
    if (run != _curlRun) return;
    if (shot == null) {
      _endCurl();
      forward ? c.next() : c.prev();
      return;
    }
    if (forward || _revealsUnder) {
      // Plain paper shows past the curl until the page underneath has
      // turned, rather than this page again.
      final next = forward ? _readyNextShot : null;
      _curl.show(
        shot,
        under: next,
        grabY: start.dy,
        origin: start,
        blankUnder: _rolls && next == null,
      );
      await WidgetsBinding.instance.endOfFrame;
      if (run != _curlRun) return;
      if (next != null) _forkNoteTurn(next, _currentCfi);
      _curlTurning = _turnUnderLiveCurl(
        c,
        forward,
        run,
        wait: const Duration(milliseconds: 700),
        leaving: shot,
      );
    } else {
      final from = _currentCfi;
      final kept = _shotBefore[_currentCfi];
      if (kept == null) {
        // The page before has to be turned to and pictured first.
        _curl.show(shot);
        _curl.stirBack();
      }
      final prev =
          kept ??
          await _turnUnderCurl(c, forward: false, cover: shot, run: run);
      if (run != _curlRun) return;
      if (prev == null) {
        _endCurl();
        return;
      }
      _forkNoteBackTurn(prev, shot, from);
      _curl.show(prev, under: shot, away: 1, grabY: start.dy, origin: start);
      if (kept != null) {
        await _turnBehindKept(c, run);
        if (run != _curlRun) return;
      }
    }
    _curlDragReady = true;
    final decided = _curlDragDecision;
    if (decided != null) {
      unawaited(_endCurlDrag(forward, decided, run));
    } else {
      _curl.follow(_curlDragPoint(forward, _curlDragLast));
    }
  }

  /// A finger held long enough to select a word is not a tap, but one that
  /// selected nothing still is. [at] is where it lifted in a page of [size].
  bool _forkHeldUp(Offset at, Size size) {
    if (!forkIsLongPress(_curlDownTime, DateTime.now())) return false;
    final fy = size.height > 0 ? at.dy / size.height : 0.5;
    _forkTapUnlessSelected(
      () => _readerTapAt(at.dx / size.width, fy, 'flutterPtr'),
    );
    return true;
  }

  /// Runs [tap] for a held press once the page says nothing is selected.
  /// The press's copies from the page's own touch events, and the other
  /// listener's report of the same press, are dropped by the tap debounce
  /// while the page is asked.
  void _forkTapUnlessSelected(void Function() tap) {
    final now = DateTime.now();
    if (now.difference(_lastReaderTap).inMilliseconds < 350) return;
    _lastReaderTap = now;
    unawaited(() async {
      Object? onPage;
      if (_selectionText == null) {
        try {
          onPage = await _epubController?.webViewController?.evaluateJavascript(
            source: 'absorbHasSelection()',
          );
        } catch (_) {}
      }
      debugPrint('[ReaderTap] held press: app selection=${_selectionText != null} page=$onPage');
      if (!mounted) return;
      final taps = forkHeldPressTaps(
        flutterSelection: _selectionText != null,
        pageSelection: onPage,
      );
      if (!taps) return;
      // Let the tap past the debounce this press set.
      _lastReaderTap = DateTime.fromMillisecondsSinceEpoch(0);
      tap();
    }());
  }

  /// Pulling back, the fold follows the finger rather than the page's edge,
  /// so the page comes in from the left instead of half of it at once. The
  /// other drawn turns go by how far across the page the finger has come.
  Offset _forkCurlDragPoint(bool forward, Offset at) {
    final w = _curl.size.width;
    if (_turnNow == 'curl') {
      final x = _readerRtl ? w - at.dx : at.dx;
      return Offset(forward ? x : 2 * x - w, at.dy);
    }
    final movement = _curlDragStart.dx - at.dx;
    final moved = forward != _readerRtl ? movement : -movement;
    // A flip turns as far as the finger has moved, as Play Books does: it
    // has gone once the finger has come 0.84 of the way across.
    if (_turnNow == 'flip') {
      final share = moved / (w * 0.84);
      final away = (forward ? share : 1 - share).clamp(0.0, 1.0);
      return Offset(w - 2 * w * away, at.dy);
    }
    final away = (moved / (w * 0.8)).clamp(0.0, 1.0);
    return Offset(w - 2 * w * away, at.dy);
  }

  void _forkCurlDragMove(PointerMoveEvent e) {
    final down = _curlDownAt;
    if (down == null || e.pointer != _curlPointer) return;
    _forkSwipes[this]?.track(e.pointer, e.timeStamp, e.localPosition.dx);
    final d = e.localPosition - down;
    final at = e.localPosition + _curlInset.topLeft;
    if (_curlDragForward == null) {
      // From near a side the page can be taken by its corner and flipped up
      // on a slant; elsewhere only a sideways drag turns it.
      final w = _curl.size.width;
      final nearSide = w > 0 && (down.dx < w * 0.3 || down.dx > w * 0.7);
      // Judged once the finger has come a little way, by which way it went.
      if (d.distance < 14) return;
      if (d.dx.abs() < d.dy.abs() * (nearSide ? 0.5 : 1.2)) {
        _curlDownAt = null;
        return;
      }
      // A finger that rested before moving was pressing to select text.
      if (_selectionText != null ||
          DateTime.now().difference(_curlDownTime) >
              const Duration(milliseconds: 400)) {
        _curlDownAt = null;
        return;
      }
      _curlDragForward = (d.dx < 0) != _readerRtl;
      // The real page turns as the drag starts, long before the finger
      // lifts; read along has to know now, or it pulls the page back to the
      // narration mid turn.
      _userMoved('swipe');
      _curlDragLast = at;
      _curlDragStart = down + _curlInset.topLeft;
      unawaited(
        _curling
            ? _forkStartCurlDragAfterTurn(
                _curlDragForward!,
                down + _curlInset.topLeft,
              )
            : _startCurlDrag(_curlDragForward!, down + _curlInset.topLeft),
      );
    }
    _curlDragLast = at;
    if (_curlDragReady) _curl.follow(_curlDragPoint(_curlDragForward!, at));
  }

  void _forkSwipeDown(PointerDownEvent e) {
    if (e.pointer != _curlPointer) return;
    _forkSwipes[this] = ForkSwipeTurn(
      e.pointer,
      e.timeStamp,
      e.localPosition.dx,
    );
    // A finger landing while the last turn is still settling: upstream drops
    // it, and the swipe then changed the page with no turn drawn, every few
    // pages when swiping quickly. Hurry the last turn instead; the drag
    // starts once it has ended (see _forkCurlDragMove).
    if (_curlDownAt == null &&
        forkSwipeWaitsForTurn(
          curlOn: _curlOn,
          curling: _curling,
          selecting: _selectionText != null,
        )) {
      _curlDownAt = e.localPosition;
      _curl.hurry();
    }
  }

  /// Starts the drag once the turn before it has ended, or drops it if that
  /// takes too long or another turn starts first.
  Future<void> _forkStartCurlDragAfterTurn(bool forward, Offset start) async {
    final run = _curlRun;
    final pointer = _curlPointer;
    final until = DateTime.now().add(forkSwipeTurnWait);
    // Another finger landing meanwhile takes over: this drag would start with
    // no finger to follow and leave the page half turned.
    bool dropped() =>
        !mounted ||
        run != _curlRun ||
        (_curlPointer != null && _curlPointer != pointer);
    while (_curling) {
      if (dropped() || DateTime.now().isAfter(until)) return;
      await WidgetsBinding.instance.endOfFrame;
    }
    if (dropped()) return;
    await _startCurlDrag(forward, start);
  }

  /// True when the finger was turning the page, so it isn't also a tap.
  /// Upstream's copy judged speed from the last few moves after the drag
  /// was recognised, so a short thumb flick, with few moves and slowing as
  /// it lifts, read as a page let go of. [ForkSwipeTurn] reads the whole
  /// stroke of the turning finger only.
  bool _forkCurlDragUp(PointerEvent e, {required bool cancelled}) {
    if (e.pointer == _curlPointer) _curlPointer = null;
    final swipe = _forkSwipes[this];
    _forkSwipes[this] = null;
    final forward = _curlDragForward;
    final down = _curlDownAt;
    _curlDownAt = null;
    if (forward == null || down == null) return false;
    _curlDragForward = null;
    final complete =
        swipe?.turns(
          at: e.timeStamp,
          // The page turns as the finger moves left.
          sign: forward != _readerRtl ? -1.0 : 1.0,
          width: _curl.size.width,
          cancelled: cancelled,
        ) ??
        false;
    _curlDragDecision = complete;
    _forkBookEnd.letGo = (_curlRun, complete);
    if (_curlDragReady) _forkCurlLetGo(forward, complete);
    return true;
  }

  /// The pictures taken for page turns show the highlight boxes where they
  /// were, so they are taken again just after upstream repaints the boxes.
  void _forkRetakeShotsAfterRepaint() {
    for (final ms in const [950, 2650]) {
      Future.delayed(Duration(milliseconds: ms), () {
        if (mounted) _forkRetakeShots();
      });
    }
  }

  void _forkNoteBackTurn(ui.Image prev, ui.Image left, String? from) =>
      _forkNoteTurn(prev, from, left: left);

  /// A turn from the page at [from] is landing on the page [here] pictures.
  void _forkNoteTurn(ui.Image here, String? from, {ui.Image? left}) {
    if (from == null) return;
    _forkLandings[this] = (
      here: here,
      left: left,
      from: from,
      looks: _shotLooks,
      moves: _relocations,
    );
  }

  /// The picture the last turn left of the page it landed on, while it still
  /// shows the page as it is now.
  ui.Image? get _forkLandedShot {
    final landed = _forkLandings[this];
    if (landed == null) return null;
    return forkLandingPictureFits(
          from: landed.from,
          now: _currentCfi,
          looksThen: landed.looks,
          looksNow: _shotLooks,
          movesSince: _relocations - landed.moves,
        )
        ? landed.here
        : null;
  }

  bool _forkHoldsPicture(ui.Image image) =>
      identical(image, _forkLandings[this]?.here) ||
      identical(image, _forkLandings[this]?.left) ||
      identical(image, _curlShot) ||
      identical(image, _forkClose.picture.image) ||
      identical(image, _nextShot) ||
      _shotBefore.values.any((shot) => identical(shot, image)) ||
      _curl.holds(image);

  /// The reader is closing: its page pictures go with it, and so does the
  /// web view's controller.
  void _forkFreePictures() {
    _forkPictures[this]?.freeAll();
    _forkBookEnd.dispose();
    _forkClose.timer?.cancel();
    _forkReleaseWebView();
  }

  /// Releases the web view's controller so a closed reader can be collected.
  ///
  /// `InAppWebView` disposes the controller through its latest widget's
  /// platform object, but the controller sits on the one that made the web
  /// view. Any rebuild in between (there always is one) left the controller's
  /// channel handler registered, and through its page handlers that kept the
  /// whole reader: one more reader in memory for every open.
  void _forkReleaseWebView() {
    try {
      _epubController?.webViewController?.dispose();
    } catch (_) {
      // The widget got there first (it never rebuilt). A second dispose
      // asserts in debug builds and does nothing in the others.
    }
  }

  /// Makes the page draw afresh: a near-invisible opacity change for a
  /// moment, which redraws its layer, alternated so each try changes it.
  /// Leaves alone an opacity the page script set itself (sentence mode).
  static const _forkRepaintPage =
      '(function(){var v=document.getElementById("viewer");if(!v)return;'
      'var o=v.style.opacity;if(o&&o!=="0.999"&&o!=="0.998")return;'
      'v.style.opacity=o==="0.999"?"0.998":"0.999";'
      'clearTimeout(window.absorbRepaintT);'
      'window.absorbRepaintT=setTimeout(function(){var p=v.style.opacity;'
      'if(p==="0.999"||p==="0.998")v.style.opacity="";},400);})()';

  Future<ui.Image?> _forkPictureOfPage() async {
    final wc = _epubController?.webViewController;
    if (wc == null) return null;
    try {
      // The web view sometimes hands back a black picture while it is still
      // drawing; turned over the page, that blacks the screen out. Try again
      // once it has drawn, and turn without the curl if it is still black.
      final started = DateTime.now();
      for (var attempt = 0; attempt < 3; attempt++) {
        if (attempt > 0) {
          await WidgetsBinding.instance.endOfFrame;
          await Future.delayed(const Duration(milliseconds: 60));
          if (!mounted) return null;
        }
        final bytes = await wc.takeScreenshot(
          screenshotConfiguration: ScreenshotConfiguration(
            compressFormat: CompressFormat.JPEG,
            quality: 92,
          ),
        );
        if (bytes == null || bytes.isEmpty) return null;
        if (!mounted) return null;
        if (await _pictureIsBlank(bytes)) {
          debugPrint(
            '[PageCurl] the picture of the page came back black (try ${attempt + 1})',
          );
          // A black picture stays black until the page repaints: dropping a
          // short chapter left of the page leaves the web view with nothing
          // to hand over until something on the page changes. Change the
          // page's layer so it draws afresh before the next try.
          if (attempt < 2) {
            await wc.evaluateJavascript(source: _forkRepaintPage);
          }
          continue;
        }
        final codec = await ui.instantiateImageCodec(bytes);
        final image = (await codec.getNextFrame()).image;
        codec.dispose();
        if (!mounted) {
          image.dispose();
          return null;
        }
        debugPrint(
          '[PageCurl] pictured the page in '
          '${DateTime.now().difference(started).inMilliseconds} ms',
        );
        (_forkPictures[this] ??= ForkPagePictures(
          (p) => p.dispose(),
        )).add(image, _forkHoldsPicture);
        return image;
      }
      return null;
    } catch (e) {
      debugPrint('[PageCurl] could not picture the page: $e');
      return null;
    }
  }

  /// The reader moved to a new page. Mid-turn, the rest waits for the turn
  /// to finish: it rebuilds the reader, which held the turn still for a
  /// tenth of a second or more and made it jump to the end.
  void _forkRelocated(EpubLocation value) {
    _forkEndRelocated();
    _forkConstellationsRelocated();
    _forkPageMoved();
    if (_curling) {
      // Turning off the start page drops a jump still waiting for its saved
      // percentage, now, as it would have.
      if (value.startCfi != _firstShownCfi) _pendingPercentJump = null;
      _relocatedInTurn = value;
      return;
    }
    _settleRelocation(value);
  }
}
