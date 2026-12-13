part of '../ebook_reader_view.dart';

// Fork-owned: the turn past a book's last page, to "You have finished" and
// back. The reader used to turn the last page onto itself. The page is drawn
// between the web view and the turn layer, so a drawn turn plays over it as
// over any page. See FORK_NOTES.md.

final _forkBookEnds = Expando<ForkBookEnd>();

/// How long a turn past the end waits for the next book and its cover when
/// they are not in yet. Past this the page comes up without them.
const _forkAfterBookWait = Duration(milliseconds: 500);

/// From here on the next book is looked up, so it is there by the last page.
const _forkAfterBookFrom = 0.9;

/// Whether the book ends where a turn was asked for: it does, it goes on, or
/// the reader left meanwhile.
enum _ForkEnds { yes, no, left }

extension _ForkReaderEnd on EbookReaderViewState {
  ForkBookEnd get _forkBookEnd =>
      _forkBookEnds[this] ??= ForkBookEnd()..addListener(_forkEndTakesRemote);

  /// A TV remote only reaches the card's buttons once one has focus, and
  /// turns pages again once the reader has it back.
  void _forkEndTakesRemote() {
    if (!AppPlatform.isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final end = _forkBookEnd;
      if (!end.shown) {
        _keysFocus.requestFocus();
      } else if (!end.shownAfter.isEmpty) {
        end.firstButton.requestFocus();
      }
    });
  }

  /// Left of the first button is back to the book, in either direction: with
  /// the card up, right goes along its buttons.
  KeyEventResult _forkFinishedKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft ||
        !AppPlatform.isTv ||
        !_forkBookEnd.firstButton.hasPrimaryFocus)
      return KeyEventResult.ignored;
    _keyTurn(false);
    return KeyEventResult.handled;
  }

  /// The page moved. Listens to the web view (a new one after each remount)
  /// and looks up the next book once the end is near.
  void _forkEndRelocated() {
    final end = _forkBookEnd;
    final wc = _epubController?.webViewController;
    if (wc == null) return;
    if (!identical(end.page, wc)) {
      end.page = wc;
      wc.addJavaScriptHandler(
        handlerName: 'forkBookAt',
        callback: (args) => _forkEndAt(
          args.isNotEmpty && args[0] == true,
          movedAt: args.length > 1 && args[1] is num ? args[1] as num : null,
        ),
      );
      wc.addJavaScriptHandler(
        handlerName: 'forkBookEnd',
        callback: (args) {
          if (!mounted || _focusView || _autoScroll || end.shown) return;
          if (args.isNotEmpty && args[0] is num) end.moved(args[0] as num);
          end.atEnd = true;
          unawaited(_forkEndTurn(true));
        },
      );
      wc.addJavaScriptHandler(
        handlerName: 'forkAutoScrollEnd',
        callback: (args) => _forkAutoScrollEnded(
          args.isNotEmpty && args[0] is num ? (args[0] as num).round() : 0,
        ),
      );
      // What the page said before it was listened to.
      unawaited(
        _forkAtEndNow().then((at) {
          if (identical(end.page, wc)) _forkEndAt(at);
        }),
      );
    }
    if (end.shown && !_curling) {
      // Laid out again beneath, perhaps for a turned phone: the picture a turn
      // back would play is of the old page.
      _curlShot = null;
      _curlShotCfi = null;
      _forkLandings[this] = null;
    }
    if (_locationsReady && _progress >= _forkAfterBookFrom)
      unawaited(_forkLoadAfter());
  }

  void _forkEndAt(bool at, {num? movedAt}) {
    if (!mounted) return;
    final end = _forkBookEnd;
    end.atEnd = at;
    if (movedAt != null) end.moved(movedAt);
    if (at) unawaited(_forkLoadAfter());
    // The chapter list, a bookmark or the narration went elsewhere, or to
    // another place on this same page.
    if (end.shown && end.movedSince && !_curling) end.show(false);
  }

  /// Asks the page, so a change of font or size since it last said never
  /// ends the book early.
  Future<bool> _forkAtEndNow() async {
    try {
      return await _epubController?.webViewController?.evaluateJavascript(
            source: 'finishTurnSlide(); absorbAtBookEnd()',
          ) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _forkLoadAfter() {
    final end = _forkBookEnd;
    final api = context.read<AuthProvider>().apiService;
    final lib = context.read<LibraryProvider>();
    if (api == null) return Future.value();
    final cover = end.cover ??= precacheImage(
      forkFinishedCover(api, widget.itemId),
      context,
      onError: (_, _) {},
    );
    if (end.loading == null && (lib.isOffline || end.failures >= 3))
      return cover;
    return end.loading ??= () async {
      final after = await forkLoadAfterBook(
        api,
        widget.itemId,
        finished: (b) =>
            lib.getProgressData('${b['id']}')?['isFinished'] == true,
      );
      if (!mounted) return;
      await Future.wait([
        cover,
        for (final id in [
          ?after.next?['id'],
          for (final b in after.picks) b['id'],
        ])
          precacheImage(
            forkFinishedCover(api, '$id'),
            context,
            onError: (_, _) {},
          ),
      ]);
      end.after = after;
      if (after.failed) {
        end.failures++;
        end.loading = null;
      }
    }();
  }

  /// Auto scroll stopped with the last page just come into view. It gets the
  /// time the chosen pace gives a page, unless the reader moves on first.
  void _forkAutoScrollEnded(int ms) {
    if (!mounted) return;
    final stopped = DateTime.now();
    final end = _forkBookEnd;
    unawaited(_forkLoadAfter());
    end.lastPage?.cancel();
    bool elsewhere() =>
        !mounted ||
        end.shown ||
        _autoScroll ||
        _focusView ||
        _readAlongOn ||
        _forkTtsActive ||
        _selectionText != null ||
        _userMovedAt.isAfter(stopped) ||
        ModalRoute.of(context)?.isCurrent != true;
    end.lastPage = Timer(
      Duration(milliseconds: ms.clamp(3000, 300000)),
      () async {
        if (elsewhere() || !await _forkAtEndNow() || elsewhere()) return;
        end.atEnd = true;
        unawaited(_forkEndTurn(true));
      },
    );
  }

  /// A step in the sentence or word view, which the finished page covers.
  void _forkFocusStep(bool forward, {bool byUser = true}) {
    if (_forkBookEnd.shown) {
      unawaited(_forkEndTurn(forward));
    } else if (_word.on) {
      _wordStep(forward, byUser: byUser);
    } else {
      _sentenceStep(forward);
    }
  }

  /// A step past the last sentence. False where a section could not be read,
  /// as the book may go on there.
  Future<bool> _forkFocusEnd() async {
    for (var s = _sentenceSection + 1; s < _spineCount; s++) {
      if (!_sentenceCache.containsKey(s)) return false;
    }
    (int, int, int) spot() => (_sentenceSection, _sentenceIndex, _word.index);
    final at = spot();
    _forkSetState(() {
      _sentencesLoading = false;
      _sentenceAtEnd = false;
    });
    _stopSentenceAuto();
    await _forkLoadAfter().timeout(_forkAfterBookWait, onTimeout: () {});
    if (mounted && _focusView && at == spot()) _forkBookEnd.show(true);
    return true;
  }

  /// A focus view lies over the page, and steps aside for the finished one.
  Widget _forkUnlessFinished(Widget view) => ListenableBuilder(
    listenable: _forkBookEnd,
    child: view,
    builder: (_, view) => Offstage(offstage: _forkBookEnd.shown, child: view),
  );

  /// A turn onto the finished page or back off it.
  /// [auto] is read along or text to speech turning, which stays on the last
  /// page.
  Future<void> _forkEndTurn(bool forward, {bool auto = false}) async {
    final end = _forkBookEnd;
    if (forward ? end.shown || auto : end.justCameUp) {
      _pendingTurns.clear();
      // A drag another turn cut short.
      if (_curling && _curlDragReady) _stopCurl();
      return;
    }
    if (_curling) _stopCurl();
    final run = ++_curlRun;
    final drawn = _curlOn && !_focusView;
    if (drawn) _curling = true;
    var elsewhere = false;
    try {
      if (forward) {
        final ends = await _forkReadyToEnd(run);
        elsewhere = ends == _ForkEnds.no && mounted && run == _curlRun;
        if (ends != _ForkEnds.yes) return;
      }
      if (!mounted || run != _curlRun) return;
      if (!drawn) {
        end.show(forward, instant: _turnNow == 'none' || _focusView);
        return;
      }
      final away = forward || _revealsUnder;
      final shot = await _forkEndShot(forward);
      if (!mounted || run != _curlRun) return;
      if (shot == null) {
        end.show(forward);
        return;
      }
      final origin = _turnOrigin(forward);
      _curl.show(shot, away: away ? 0 : 1, origin: origin, grabY: origin.dy);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || run != _curlRun) return;
      if (away) {
        end.show(forward);
        await WidgetsBinding.instance.endOfFrame;
        if (run != _curlRun) return;
      }
      await _settleCurl(away: away, laying: !away);
      if (!mounted || run != _curlRun || away) return;
      end.show(false);
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      if (forward) end.landed();
      if (drawn && mounted && run == _curlRun) _endCurl();
      // Not the end after all: the turn asked for is a plain one.
      if (elsewhere) unawaited(_forkTurnPage(true));
    }
  }

  /// Whether the book really ends here, once what comes after it is in or
  /// has had its time.
  Future<_ForkEnds> _forkReadyToEnd(int run) async {
    await _peeking;
    if (run != _curlRun) return _ForkEnds.left;
    if (!await _forkAtEndNow()) {
      _forkBookEnd.atEnd = false;
      return _ForkEnds.no;
    }
    if (!mounted) return _ForkEnds.left;
    await _forkLoadAfter().timeout(_forkAfterBookWait, onTimeout: () {});
    // A turn back or a jump meanwhile wins.
    return await _forkAtEndNow() ? _ForkEnds.yes : _ForkEnds.left;
  }

  /// The picture a drawn turn needs: the book's last page, or for a turn
  /// back that dissolves the page it leaves, the finished page.
  Future<ui.Image?> _forkEndShot(bool forward) async {
    if (!forward && _revealsUnder) {
      final image = await _forkBookEnd.takePicture(
        MediaQuery.devicePixelRatioOf(context),
      );
      if (image != null) {
        (_forkPictures[this] ??= ForkPagePictures(
          (p) => p.dispose(),
        )).add(image, _forkHoldsPicture);
      }
      return image;
    }
    final landed = _forkLandedShot;
    _forkLandings[this] = null;
    final ready = _readyCurlShot ?? landed;
    if (ready == null) return _pictureOfPage();
    // Kept for the turn back: the last page stays as it is meanwhile.
    _curlShot = ready;
    _curlShotCfi = _currentCfi;
    return ready;
  }

  /// A finger turning onto the finished page or back off it, where the turn
  /// is drawn.
  Future<void> _forkEndDrag(bool forward, Offset start) async {
    final end = _forkBookEnd;
    if (forward && end.shown) return;
    final run = ++_curlRun;
    _curling = true;
    _curlDragReady = false;
    if (forward) {
      final ends = await _forkReadyToEnd(run);
      if (!mounted || run != _curlRun) return;
      if (ends == _ForkEnds.no) return _forkStartCurlDrag(true, start);
      if (ends == _ForkEnds.left) return _endCurl();
    }
    if (!mounted || run != _curlRun) return;
    final shot = await _forkEndShot(forward);
    if (!mounted || run != _curlRun) return;
    if (shot == null) {
      _endCurl();
      end.show(forward);
      return;
    }
    final away = forward || _revealsUnder;
    _curl.show(shot, away: away ? 0 : 1, grabY: start.dy, origin: start);
    if (away) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || run != _curlRun) return;
      end.show(forward);
    }
    end.dragRun = run;
    _curlDragReady = true;
    final complete = end.lifted(
      run,
      held: _curlDragForward != null,
      decision: _curlDragDecision,
    );
    if (complete != null) {
      unawaited(_forkEndDragDone(forward, complete, run));
    } else {
      _curl.follow(_curlDragPoint(forward, _curlDragLast));
    }
  }

  Future<void> _forkEndDragDone(bool forward, bool complete, int run) async {
    _curlDragReady = false;
    try {
      await _curl.settle(away: forward || _revealsUnder ? complete : !complete);
      if (!mounted || run != _curlRun) return;
      _forkBookEnd.show(forward == complete);
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      if (mounted && run == _curlRun) _endCurl();
    }
  }

  /// The finger lifted: upstream's end of a drag, or the finished page's,
  /// where the web view has no page to turn back.
  void _forkCurlLetGo(bool forward, bool complete) => unawaited(
    _forkBookEnd.dragRun == _curlRun
        ? _forkEndDragDone(forward, complete, _curlRun)
        : _endCurlDrag(forward, complete, _curlRun),
  );

  Widget _forkFinishedLayer() {
    final end = _forkBookEnd;
    final palette = _resolvePalette(context);
    final scroll = _scroll && !_focusView;
    final mirrored = readerTurnsMirrored(
      rtl: _readerRtl,
      scroll: _scroll,
      focusView: _focusView,
    );
    final drawn = _curlOn && !_focusView;
    return Positioned.fill(
      child: ForkFinishedLayer(
        end: end,
        from: scroll ? const Offset(0, 1) : Offset(mirrored ? -1 : 1, 0),
        dragBack: !drawn,
        child: (context) => ColoredBox(
          color: palette.bgColor,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _forkFinishedKey,
            child: Padding(
              padding: _curlInset,
              child: LayoutBuilder(
                builder: (context, box) => Listener(
                  onPointerDown: drawn ? _curlDragDown : null,
                  onPointerMove: drawn ? _curlDragMove : null,
                  onPointerUp: drawn ? _curlDragUp : null,
                  onPointerCancel: drawn
                      ? (e) => _curlDragUp(e, cancelled: true)
                      : null,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) =>
                        _forkFinishedTap(d.localPosition, box.biggest),
                    child: RepaintBoundary(
                      key: end.picture,
                      child: ColoredBox(
                        color: palette.bgColor,
                        child: Material(
                          type: MaterialType.transparency,
                          child: _forkFinishedPage(palette),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _forkFinishedPage(_ReaderPalette palette) {
    final api = context.read<AuthProvider>().apiService;
    return ForkFinishedPage(
      title: widget.title,
      after: _forkBookEnd.shownAfter,
      background: palette.bgColor,
      ink: palette.fgColor,
      flat: PlayerSettings.einkMode,
      firstButton: _forkBookEnd.firstButton,
      cover: (id) =>
          api == null ? null : forkFinishedCover(api, id ?? widget.itemId),
      onOpen: (book) => unawaited(_forkOpenAfter(book)),
    );
  }

  /// The reader's own tap zones, so a tap that turns back on a page turns
  /// back here, and the middle still brings the controls up.
  void _forkFinishedTap(Offset at, Size size) {
    if (size.isEmpty) return;
    var x = at.dx / size.width;
    if (readerTurnsMirrored(
      rtl: _readerRtl,
      scroll: _scroll,
      focusView: _focusView,
    ))
      x = 1 - x;
    _commitReaderTap(
      _scroll && !_focusView
          ? 'menu'
          : _tapZones.actionAt(x, at.dy / size.height),
    );
  }

  /// Closes this book, then opens [book] in the reader, or its page when it
  /// has no ebook. One reader at a time: both would fight over the system
  /// bars and the saved spot.
  Future<void> _forkOpenAfter(Map<String, dynamic> book) async {
    final route = ModalRoute.of(context);
    final nav = Navigator.of(context, rootNavigator: true);
    final api = context.read<AuthProvider>().apiService;
    final id = '${book['id']}';
    if (route == null || !route.isCurrent || _forkOpeningAfter[this] == true)
      return;
    _forkOpeningAfter[this] = true;
    try {
      final item = await api?.getLibraryItem(id);
      if (!mounted || !route.isCurrent) return;
      if (item == null) {
        showOverlayToast(
          context,
          'Could not open this book',
          icon: Icons.error_outline_rounded,
        );
        return;
      }
      final file = resolveEbookFile(item);
      _handleClose();
      await route.completed;
      if (!nav.mounted) return;
      if (file != null && canReadEbook(file)) {
        await openEbookReader(
          nav.context,
          itemId: id,
          title: forkBookTitle(item),
          ebookFile: file,
        );
      } else {
        showBookDetailSheet(nav.context, id);
      }
    } finally {
      _forkOpeningAfter[this] = null;
    }
  }
}

final _forkOpeningAfter = Expando<bool>();
