part of '../ebook_reader_view.dart';

/// Closing the book smoothly. The page is a web view, a platform view that
/// can't keep up when it is moved frame by frame, so it shook as the reader
/// slid or shrank away. While the book closes a still picture of the page
/// stands in for it.
///
/// The system bars stay hidden until the reader has gone (upstream's
/// dispose brings them back): bringing them back as the close started
/// stalled its first frames by 25-50 ms on a Pixel 9 Pro XL, even with the
/// book's own layout held. The screens behind keep the bars' room instead
/// (`held_insets.dart`), so they don't jump as the bars return.

class _ForkClose {
  final picture = ForkClosePicture<ui.Image>();
  Timer? timer;

  /// The book has reached its saved place since it opened.
  bool settled = false;

  /// The page it opened at has been pictured, or tried.
  bool pictured = false;

  /// The page it opened at is the next to be pictured.
  bool get opening => settled && !pictured;
}

final _forkCloses = Expando<_ForkClose>();

extension _ForkReaderClose on EbookReaderViewState {
  _ForkClose get _forkClose => _forkCloses[this] ??= _ForkClose();

  /// The page as a picture, while it is still the page on screen. A page
  /// turn's own picture serves when turns are drawn.
  ui.Image? get _forkReadyClosePicture =>
      _readyCurlShot ?? _forkClose.picture.ready(_forkPageKey, _shotLooks);

  /// The page on screen: where it starts, the window it is laid out for,
  /// and, scrolled, each stop, since a short scroll keeps the same start.
  String? get _forkPageKey => _currentCfi == null
      ? null
      : '$_currentCfi $_viewerPaddingSize ${_scroll ? _relocations : ''}';

  /// How long a page sits before it is pictured. The page a book opens at
  /// is pictured at once, under the opening screen: the picture holds up
  /// Android's main thread for 100-200 ms, which would stall that screen's
  /// fade or a quick close.
  Duration _forkPictureAfter(Duration usual) =>
      _forkClose.opening ? _forkPageDraws : usual;

  static const _forkPageDraws = Duration(milliseconds: 120);

  /// Pictures the page a moment after it settles, so a close can start on
  /// it at once. Drawn turns picture the page anyway; this covers the rest.
  /// Not while auto scrolling, which the picture would make stutter, nor on
  /// e-ink, which closes without a motion.
  void _forkQueueClosePicture() {
    final close = _forkClose;
    close.timer?.cancel();
    if (_curlOn || _autoScroll || PlayerSettings.einkMode) return;
    final after = _forkPictureAfter(const Duration(milliseconds: 700));
    close.timer = Timer(after, () async {
      if (!mounted || _curling || _autoScroll) return;
      if (_shooting) return _forkQueueClosePicture();
      final page = _forkPageKey;
      final looks = _shotLooks;
      if (!close.picture.wants(page, looks)) return;
      close.pictured = close.settled;
      _shooting = true;
      ui.Image? shot;
      try {
        shot = await _pictureOfPage();
      } finally {
        _shooting = false;
      }
      if (shot == null || !mounted) return;
      if (_forkPageKey != page || _shotLooks != looks) return;
      close.picture.put(shot, page, looks);
    });
  }

  /// The page's pictures are taken again because its highlight boxes
  /// settled. The old one stays for a close until the new one is in.
  void _forkRetakeShots() {
    final old = _readyCurlShot;
    _refreshCurlShot();
    _forkClose.picture.carry(old, _forkPageKey, _shotLooks);
  }

  /// The page as a picture for a close that found none ready. No more
  /// pictures are queued, and one already being taken is waited for rather
  /// than a second taken beside it: each blocks Android's main thread for
  /// 100-200 ms, which showed as 50 ms stalls at the start of the close.
  Future<ui.Image?> _forkClosePictureNow() async {
    _curlShotTimer?.cancel();
    final close = _forkClose;
    close.timer?.cancel();
    for (var waited = 0; _shooting && waited < 400; waited += 16) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    if (!mounted) return null;
    final ready = _forkReadyClosePicture;
    if (ready != null) return ready;
    final page = _forkPageKey;
    final looks = _shotLooks;
    final shot = await _pictureOfPage();
    if (shot == null || !mounted) return null;
    close.picture.put(shot, page, looks);
    return shot;
  }

  /// [viewer], swapped for a picture of the page while the book closes.
  Widget _forkCloseable(Widget viewer) => _ForkClosingPage(
    ready: () => _forkReadyClosePicture,
    take: _forkClosePictureNow,
    color: () => _resolvePalette(context).bgColor,
    child: viewer,
  );

  /// The opening screen (reader_opening.dart) gives way to a book that
  /// could not be opened, which has no page to settle.
  void _forkShowOpenError() {
    if (!_loading && _entered && (_error != null || _cachedFile == null)) {
      ForkOpeningScreen.done(context);
    }
  }

  /// The page moved. The first move after the book loaded and was sent to
  /// its saved place (`_didLoadRescue`) is it arriving there; a moment
  /// later, once it has drawn, it is the page to read. Not the start page
  /// shown while a saved percentage waits for the book's index.
  void _forkPageMoved() {
    if (_forkClose.settled || !_didLoadRescue) return;
    if (_pendingPercentJump != null) return;
    _forkClose.settled = true;
    unawaited(_forkShowPage());
  }

  /// Lifts the opening screen once the page has drawn and been pictured.
  Future<void> _forkShowPage() async {
    await Future<void>.delayed(_forkPageDraws);
    // E-ink takes no pictures.
    final wait = PlayerSettings.einkMode ? 0 : 400;
    for (var waited = 0; waited < wait; waited += 16) {
      if (!mounted || _forkReadyClosePicture != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    if (!mounted) return;
    debugPrint(
      '[ReaderOpen] page settled, pictured: ${_forkReadyClosePicture != null}',
    );
    ForkOpeningScreen.done(context);
  }
}

class _ForkClosingPage extends StatefulWidget {
  const _ForkClosingPage({
    required this.ready,
    required this.take,
    required this.color,
    required this.child,
  });

  final ui.Image? Function() ready;
  final Future<ui.Image?> Function() take;
  final Color Function() color;
  final Widget child;

  @override
  State<_ForkClosingPage> createState() => _ForkClosingPageState();
}

class _ForkClosingPageState extends State<_ForkClosingPage> {
  ModalRoute<dynamic>? _page;
  Animation<double>? _route;
  bool _closing = false;
  // The close can no longer turn back, so the web view is let go.
  bool _gone = false;
  // Its own handle, so the picture outlives the reader letting go of its
  // own while a back swipe is held.
  ui.Image? _shot;

  void _keepShot(ui.Image? image) {
    final old = _shot;
    _shot = image?.clone();
    old?.dispose();
  }

  @override
  void initState() {
    super.initState();
    ForkOpeningScreen.pageBuilt(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _page = ModalRoute.of(context);
    final route = _page?.animation;
    if (identical(route, _route)) return;
    _route?.removeListener(_moved);
    _route?.removeStatusListener(_statusMoved);
    _route = route;
    route?.addListener(_moved);
    route?.addStatusListener(_statusMoved);
  }

  @override
  void dispose() {
    _route?.removeListener(_moved);
    _route?.removeStatusListener(_statusMoved);
    _keepShot(null);
    super.dispose();
  }

  void _statusMoved(AnimationStatus status) {
    _moved();
    // The navigator marks the route popped just after it starts reversing.
    if (status == AnimationStatus.reverse) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _letGo());
    }
  }

  // Once the close is committed the hidden web view only costs: Android
  // keeps redrawing its view tree on the main thread, which made Flutter's
  // frames start late (25-58 ms apart on a 120 Hz screen). Nothing brings
  // the book back after a pop, so it leaves the tree.
  void _letGo() {
    if (!mounted || _gone || _shot == null) return;
    if (_page?.isCurrent ?? true) return;
    debugPrint('[ReaderClose] web view let go');
    setState(() => _gone = true);
  }

  // The page only exists once the book has opened, so the route moving off
  // full means it is closing (or a back swipe is held). The status turns
  // before the first frame that moves, so the picture is in by then.
  void _moved() {
    final route = _route;
    final closing =
        route != null &&
        (route.value < 1 || route.status == AnimationStatus.reverse);
    if (closing == _closing) return;
    setState(() {
      _closing = closing;
      _keepShot(closing ? widget.ready() : null);
    });
    if (closing) {
      debugPrint('[ReaderClose] closing, picture ready: ${_shot != null}');
      ForkPageStill(_shot != null, color: widget.color()).dispatch(context);
    }
    if (closing && _shot == null) _takePicture();
  }

  Future<void> _takePicture() async {
    final started = DateTime.now();
    final shot = await widget.take();
    debugPrint(
      '[ReaderClose] pictured the page in '
      '${DateTime.now().difference(started).inMilliseconds}ms',
    );
    if (mounted && _closing && shot != null) _show(shot);
  }

  void _show(ui.Image shot) {
    setState(() => _keepShot(shot));
    ForkPageStill(true, color: widget.color()).dispatch(context);
    _letGo();
  }

  @override
  Widget build(BuildContext context) {
    final shot = _closing ? _shot : null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Kept, only not drawn, so a cancelled back swipe finds the book
        // as it was.
        _gone
            ? const SizedBox.shrink()
            : Visibility.maintain(visible: shot == null, child: widget.child),
        if (shot != null) RawImage(image: shot, fit: BoxFit.fill),
      ],
    );
  }
}
