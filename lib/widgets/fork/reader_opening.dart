import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../../providers/library_provider.dart';
import '../../services/fork/cover_cache.dart';
import '../../services/fork/theme/theme_store.dart';
import '../../services/player_settings.dart' show PlayerSettings;
import '../expressive.dart' show AdaptiveSpinner;

/// The cover an opening book shows: the one the mini player and the Library
/// grid draw, so it is on the phone already. Null when the book has none.
ImageProvider? forkOpeningCover(BuildContext context, String itemId) {
  final lib = context.read<LibraryProvider>();
  final url = lib.getCoverUrl(itemId);
  if (url == null || url.isEmpty) return null;
  if (url.startsWith('/')) return FileImage(File(url));
  return CachedNetworkImageProvider(
    url,
    cacheKey: CoverCache.keyFor(url),
    headers: lib.mediaHeaders,
  );
}

/// What an opening EPUB shows until its page is ready to read: the app's own
/// loading screen, the book's cover and title over a spinner.
///
/// The book passes through several screens on its way in (the EPUB gate's
/// spinner, the reader's own on the page colour, the web view's black first
/// frames, the page before it jumps to the saved place), each with its own
/// colours. This one stays over all of them, so the open keeps one look and
/// one spinner, and then fades into the page.
class ForkOpeningScreen extends StatefulWidget {
  const ForkOpeningScreen({
    super.key,
    required this.title,
    required this.child,
    this.cover,
  });

  final String title;
  final ImageProvider? cover;
  final Widget child;

  /// How long the screen takes to give way to the page.
  static const fade = Duration(milliseconds: 150);

  /// How long a built page may take to settle before it is shown anyway.
  static const cap = Duration(seconds: 3);

  /// The page is being built and starts its [cap]. Before that the book may
  /// still be downloading, which takes as long as it takes.
  static void pageBuilt(BuildContext context) =>
      context.findAncestorStateOfType<_ForkOpeningScreenState>()?._pageBuilt();

  /// What is underneath is ready to be seen: the page, or an error. Safe to
  /// call from a build, and again later.
  static void done(BuildContext context) =>
      context.findAncestorStateOfType<_ForkOpeningScreenState>()?._done();

  @override
  State<ForkOpeningScreen> createState() => _ForkOpeningScreenState();
}

class _ForkOpeningScreenState extends State<ForkOpeningScreen> {
  bool _shown = false;
  bool _gone = false;
  Timer? _capTimer;

  /// The spacing the screen opened with: the reader hides the system bars
  /// under it, which would move the title and the spinner.
  MediaQueryData? _spacing;

  void _pageBuilt() {
    if (_shown || _capTimer != null) return;
    _capTimer = Timer(ForkOpeningScreen.cap, () {
      debugPrint('[ReaderOpen] page not settled in time, showing it');
      _done();
    });
  }

  void _done() {
    if (_shown) return;
    _shown = true;
    // A fade on e-ink is a few smeared greys, so there it just goes.
    _gone = PlayerSettings.einkMode;
    _capTimer?.cancel();
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _capTimer?.cancel();
    super.dispose();
  }

  Widget _screen(BuildContext context) {
    final live = MediaQuery.of(context);
    if (_spacing?.size != live.size) _spacing = live;
    return MediaQuery(
      data: live.copyWith(
        padding: _spacing!.padding,
        viewPadding: _spacing!.viewPadding,
      ),
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 72,
          titleSpacing: 4,
          title: _OpeningHeader(title: widget.title, cover: widget.cover),
        ),
        body: const Center(child: AdaptiveSpinner(strokeWidth: 2)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (!_gone)
        IgnorePointer(
          ignoring: _shown,
          child: AnimatedOpacity(
            opacity: _shown ? 0 : 1,
            duration: ForkOpeningScreen.fade,
            onEnd: () {
              if (_shown && mounted) setState(() => _gone = true);
            },
            child: Builder(builder: _screen),
          ),
        ),
    ],
  );
}

/// The cover and the title beside it, as the finished page sets a title.
///
/// They come up together once the cover is in, which from the phone is
/// within the screen's first frames. A cover that isn't there by [_wait]
/// is left out, rather than dropping in late and pushing the title along.
class _OpeningHeader extends StatefulWidget {
  const _OpeningHeader({required this.title, required this.cover});

  final String title;
  final ImageProvider? cover;

  @override
  State<_OpeningHeader> createState() => _OpeningHeaderState();
}

class _OpeningHeaderState extends State<_OpeningHeader> {
  static const _wait = Duration(milliseconds: 150);
  static const _height = 52.0;

  ImageStream? _stream;
  late final _listener = ImageStreamListener(
    _loaded,
    onError: (_, _) => _show(),
  );
  Timer? _waitTimer;
  ImageInfo? _cover;
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shown || _stream != null) return;
    final cover = widget.cover;
    if (cover == null) {
      _shown = true;
      return;
    }
    _waitTimer = Timer(_wait, _show);
    _stream = cover.resolve(createLocalImageConfiguration(context))
      ..addListener(_listener);
  }

  void _loaded(ImageInfo image, bool synchronous) {
    if (_shown) return image.dispose();
    _cover = image;
    _show(now: synchronous);
  }

  void _show({bool now = false}) {
    _waitTimer?.cancel();
    if (_shown) return;
    _shown = true;
    // In memory already, it answers before this is first built.
    if (!now && mounted) setState(() {});
  }

  @override
  void dispose() {
    _waitTimer?.cancel();
    _stream?.removeListener(_listener);
    _cover?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown) return const SizedBox.shrink();
    final cover = _cover?.image;
    return Row(
      children: [
        if (cover != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: RawImage(
              image: cover,
              height: _height,
              // Its own shape, square or portrait, within reason.
              width: _height * (cover.width / cover.height).clamp(0.5, 1.2),
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          ),
          const SizedBox(width: 14),
        ],
        Expanded(
          child: Text(
            widget.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: ForkTheme.serifFont,
              fontSize: 20,
              height: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}
