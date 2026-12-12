import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../services/fork/haptics.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/library_provider.dart';
import '../../services/audio_player_service.dart';
import '../../services/chromecast_service.dart';
import '../../services/native_tab_bar.dart';
import '../../utils/app_platform.dart';
import '../../utils/duration_format.dart';
import 'frosted_pill.dart';
import 'held_insets.dart';
import 'mini_player_rules.dart';
import 'player_route.dart';

export 'mini_player_rules.dart';
export 'player_route.dart' show ForkExpandedCardRoute, ForkPlayerAnchor;
export 'follow_playback.dart';

/// The card under [key] (a [ForkMiniPlayer]'s), for the full player to morph
/// from, or null when it isn't laid out on screen.
ForkPlayerAnchor? forkMiniPlayerAnchor(GlobalKey key) {
  final state = key.currentState;
  return state is _ForkMiniPlayerState ? state._anchor() : null;
}

/// How far toasts sit higher on phones, to clear the mini player: the room
/// the card takes on screen now, so none while it is hidden, away (Settings,
/// Customize home), empty or scrolled off with the nav.
double forkToastLift() => AppPlatform.lacksPhonePlugins
    ? 0
    : _RenderBottomLayers.cardRoom > 0
    ? _RenderBottomLayers.cardRoom + 12
    : 0;

/// Whether audio is playing, locally or on a cast (buffering included).
bool _forkAudible(AudioPlayerService player, ChromecastService cast) =>
    (player.hasBook && player.isPlaying) ||
    (cast.holdsCast && cast.isReceiverActive);

/// Opening an ebook with no audio playing hides the mini player, as a swipe
/// down does: the paused book's card has no business over the reading.
/// `ebook_router.dart` calls it.
void forkMiniPlayerReading() {
  if (AppPlatform.lacksPhonePlugins) return;
  if (forkMiniPlayerHidesForReading(
    playing: _forkAudible(AudioPlayerService(), ChromecastService()),
  )) {
    ForkMiniPlayer.hidden.value = true;
  }
}

/// Fork: the phone shell's mini player, a card above the nav bar in place of
/// the Absorbing tab (`player_tab.dart` places it). It shows the book the
/// full player would open (the loaded one, else the front Absorbing card)
/// with back, play/pause and forward, and a progress line on its bottom
/// edge. A tap anywhere but a button, or a swipe up, opens the full player,
/// whose frame grows out of the card's and shrinks back into it, the cover
/// flying between the two; a swipe up draws that morph under the finger
/// ([ForkPlayerMorphPreview]) and hands it to the player's route. It
/// hides with the nav bar when scrolling down.
///
/// A swipe down hides it ([hidden]) until audio next starts playing; its
/// room folds away with it, so the page's floating switchers drop with it.
/// A swipe left or right clears it the same way and pauses what plays.
/// With nothing to open it takes no room.
class ForkMiniPlayer extends StatefulWidget {
  final VoidCallback onOpen;
  final VoidCallback onPlayPause;

  /// The item the player opens with nothing loaded (the front Absorbing
  /// card), from the shell, so the card shows the book the player opens.
  final Map<String, dynamic>? Function() frontItem;

  /// Whether a swipe up may open the player now.
  final bool Function() canOpen;

  /// Opens the player from where a swipe up left the morph, at its speed
  /// (route values a second).
  final void Function(double at, double velocity) onOpenAt;

  /// On a screen with no place for the player (Settings, Customize home):
  /// it folds away as when hidden, without being dismissed.
  final bool away;

  const ForkMiniPlayer({
    super.key,
    required this.onOpen,
    required this.onPlayPause,
    required this.frontItem,
    required this.canOpen,
    required this.onOpenAt,
    this.away = false,
  });

  static const double height = 64;

  /// Hidden by a swipe down or by opening an ebook, until audio next plays.
  /// A fresh start begins hidden too, so the last book played doesn't sit
  /// there until something plays or the player is opened.
  static final hidden = ValueNotifier<bool>(true);

  /// Whether anything has played or the player has opened since the app
  /// started; until then [bringBack] leaves the card hidden.
  static bool _engaged = false;

  /// Brings back a swiped-away card (a book's sheet opening), but not the
  /// one hidden at a fresh start.
  static void bringBack() {
    if (_engaged) hidden.value = false;
  }

  /// Shows the card: audio started or the player opened.
  static void show() {
    _engaged = true;
    hidden.value = false;
  }

  @override
  State<ForkMiniPlayer> createState() => _ForkMiniPlayerState();
}

class _ForkMiniPlayerState extends State<ForkMiniPlayer>
    with TickerProviderStateMixin {
  final _player = AudioPlayerService();
  final _cast = ChromecastService();
  int _back = 10;
  int _forward = 30;
  bool _speedAdjusted = true;
  String? _skipLib;

  final _cardKey = GlobalKey();
  final _coverKey = GlobalKey();

  /// The cover as last built, at the full player's size, for it to fly.
  Widget _flightImage = const SizedBox();

  /// A swipe up's share of the morph, drawn by [_preview] until it hands
  /// over to the player's route.
  late final AnimationController _drag = AnimationController(vsync: this);
  OverlayEntry? _preview;
  ForkPlayerAnchor? _dragAnchor;
  double _dragSpan = 1;

  /// The swipe's speed in morph values a second, smoothed.
  double _dragSpeed = 0;
  Duration? _lastMove;

  /// Where the swipe hands over even with the finger still moving: just
  /// before the player's content starts to show, which the preview can't.
  static const _handOver = 0.45;

  /// 0 shown, 1 hidden: the card fades and drops while its room folds
  /// away. A swipe down drives it under the finger.
  late final AnimationController _hide = AnimationController(
    vsync: this,
    value: _hiddenNow ? 1 : 0,
  );
  bool _dismissing = false;

  /// A swipe down's travel to hide the card: its height and margins.
  static const _hideSpan = ForkMiniPlayer.height + 12;

  /// A sideways swipe's travel, in pixels; thrown off the screen it clears
  /// the card.
  late final AnimationController _slide = AnimationController.unbounded(
    vsync: this,
  );

  void _slideUpdate(DragUpdateDetails d) {
    if (_hide.value > 0) return;
    _slide.value += d.primaryDelta ?? 0;
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    _slideThreshold.update(
      forkSwipeClears(x: _slide.value, vx: 0, width: width),
    );
  }

  /// The sideways clear's and the swipe down's threshold haptics.
  final _slideThreshold = ForkSwipeThreshold();
  final _hideThreshold = ForkSwipeThreshold();

  void _slideEnd(double vx, {bool cancelled = false}) {
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    final x = _slide.value;
    final thrown = !cancelled && forkSwipeClears(x: x, vx: vx, width: width);
    _slideThreshold.release(thrown);
    if (!thrown) {
      _slide.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    _slide
        .animateTo(
          x.sign * width,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (mounted) _clear();
        });
  }

  /// Cleared: what plays pauses, and the card stays away until audio plays
  /// again. Hidden first, so the pause doesn't count as a change to come
  /// back for.
  void _clear() {
    ForkMiniPlayer.hidden.value = true;
    if (_cast.holdsCast) {
      // Paused while buffering too, so the cast doesn't play on.
      unawaited(_cast.pause());
    } else if (_player.hasBook && _player.isPlaying) {
      unawaited(_player.pause());
    }
  }

  /// A tap opens the player, but not one that ends a sideways swipe.
  void _tap() {
    if (_slide.value != 0 || _slide.isAnimating) return;
    widget.onOpen();
  }

  void _onHidden() {
    // Shown again, the card is back where it belongs.
    if (!ForkMiniPlayer.hidden.value) _slide.value = 0;
    _animateHide();
  }

  bool get _hiddenNow => ForkMiniPlayer.hidden.value || widget.away;

  @override
  void didUpdateWidget(ForkMiniPlayer old) {
    super.didUpdateWidget(old);
    if (old.away != widget.away) _animateHide();
  }

  void _animateHide() => _hide.animateTo(
    _hiddenNow ? 1 : 0,
    duration: const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
  );

  void _swipeUpdate(DragUpdateDetails d) {
    final dy = d.primaryDelta ?? 0;
    if (_dismissing) {
      _hide.value = (_hide.value + dy / _hideSpan).clamp(0.0, 1.0);
      _hideThreshold.update(forkSwipeHides(hide: _hide.value, v: 0));
      return;
    }
    // Easing back from the last swipe: this one starts once it has.
    if (_drag.isAnimating) return;
    if (_preview == null) {
      if (dy > 0) {
        _hide.stop();
        _dismissing = true;
        _hide.value = (_hide.value + dy / _hideSpan).clamp(0.0, 1.0);
        return;
      }
      if (dy >= 0 || !widget.canOpen()) return;
      final anchor = _anchor();
      if (anchor == null) return;
      _dragAnchor = anchor;
      _dragSpan = ForkPlayerMorphPreview.span(
        anchor,
        MediaQuery.sizeOf(context),
      );
      _drag.value = 0;
      _dragSpeed = 0;
      _lastMove = null;
      _preview = OverlayEntry(
        builder: (_) => ForkPlayerMorphPreview(anchor: anchor, t: _drag),
      );
      Overlay.of(context, rootOverlay: true).insert(_preview!);
    }
    final step = -dy / _dragSpan;
    final now = d.sourceTimeStamp;
    if (now != null && _lastMove != null && now > _lastMove!) {
      final v = step / ((now - _lastMove!).inMicroseconds / 1e6);
      _dragSpeed = _dragSpeed * 0.6 + v * 0.4;
    }
    _lastMove = now;
    _drag.value = (_drag.value + step).clamp(0.0, 1.0);
    if (_drag.value >= _handOver) _handOff(_dragSpeed);
  }

  void _swipeEnd(double vy, {bool cancelled = false}) {
    if (_dismissing) {
      _dismissing = false;
      final v = vy / _hideSpan;
      final hides = !cancelled && forkSwipeHides(hide: _hide.value, v: v);
      _hideThreshold.release(hides);
      if (hides) ForkMiniPlayer.hidden.value = true;
      // Hidden, or not far enough: settles either way.
      _animateHide();
      return;
    }
    if (_preview == null || _dragAnchor == null) return;
    final v = -vy / _dragSpan;
    // A cancelled swipe (something else took the screen) always goes back.
    if (!cancelled && (v > 0.8 || (v > -0.8 && _drag.value > 0.25))) {
      _handOff(v);
    } else {
      // Not far or fast enough: back into the card.
      _drag
          .animateBack(
            0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
          )
          .whenCompleteOrCancel(_removePreview);
    }
  }

  void _handOff(double velocity) {
    if (_dragAnchor == null) return;
    _dragAnchor = null;
    widget.onOpenAt(_drag.value, velocity.clamp(0.5, 8.0));
    // The route paints from the next frame; the preview goes after it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _removePreview());
  }

  void _removePreview() {
    _preview
      ?..remove()
      ..dispose();
    _preview = null;
    _dragAnchor = null;
    if (mounted) _drag.value = 0;
  }

  ForkPlayerAnchor? _anchor() {
    // Hidden, the player opens with its own drop and fade.
    if (!mounted || _hide.value > 0) return null;
    Rect? rect(GlobalKey k) {
      final box = k.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return null;
      return box.localToGlobal(Offset.zero) & box.size;
    }

    final card = rect(_cardKey);
    final cover = rect(_coverKey);
    final screen = MediaQuery.sizeOf(context);
    // Off screen, or measured before a rotation the card hasn't been laid
    // out for yet (it sits under the player).
    if (card == null ||
        cover == null ||
        card.bottom > screen.height + 1 ||
        card.right > screen.width + 1) {
      return null;
    }
    return ForkPlayerAnchor(
      card: card,
      cover: cover,
      radius: 10,
      coverImage: _flightImage,
    );
  }

  // The line and time left move slowly; a one second tick keeps them
  // current without a per-frame position stream.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _player.addListener(_onPlayer);
    _cast.addListener(_onPlayer);
    _wasPlaying = _playing;
    // Already playing at a fresh start (playback resumed): show it.
    if (_wasPlaying && !ForkMiniPlayer._engaged) ForkMiniPlayer.show();
    ForkMiniPlayer.hidden.addListener(_onHidden);
    PlayerSettings.settingsChanged.addListener(_loadSkips);
    _loadSkips();
    _syncTick();
  }

  @override
  void dispose() {
    _player.removeListener(_onPlayer);
    _cast.removeListener(_onPlayer);
    ForkMiniPlayer.hidden.removeListener(_onHidden);
    PlayerSettings.settingsChanged.removeListener(_loadSkips);
    _tick?.cancel();
    _preview
      ?..remove()
      ..dispose();
    _preview = null;
    _drag.dispose();
    _hide.dispose();
    _slide.dispose();
    super.dispose();
  }

  bool get _playing => _forkAudible(_player, _cast);
  bool _wasPlaying = false;

  void _onPlayer() {
    final playing = _playing;
    if (forkMiniPlayerReturns(wasPlaying: _wasPlaying, playing: playing)) {
      ForkMiniPlayer.show();
    }
    _wasPlaying = playing;
    _syncTick();
    if (_player.currentLibraryId != _skipLib) _loadSkips();
    if (mounted) setState(() {});
  }

  void _syncTick() {
    if (_playing) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  void _loadSkips() {
    final libId = _player.currentLibraryId;
    _skipLib = libId;
    // A later library's lookup wins: one that resolves late is dropped.
    PlayerSettings.getEffectiveBackSkip(libraryId: libId).then((v) {
      if (mounted && libId == _skipLib && v != _back) setState(() => _back = v);
    });
    PlayerSettings.getEffectiveForwardSkip(libraryId: libId).then((v) {
      if (mounted && libId == _skipLib && v != _forward) {
        setState(() => _forward = v);
      }
    });
    // Time left as the full player shows it.
    PlayerSettings.getSpeedAdjustedTime().then((v) {
      if (mounted && v != _speedAdjusted) setState(() => _speedAdjusted = v);
    });
  }

  /// The skip icon; amounts without one of their own carry their seconds,
  /// as the desktop bar's do.
  Widget _skipIcon(int s, bool forward, Color color) {
    final builtIn = switch ((s, forward)) {
      (5, true) => Icons.forward_5_rounded,
      (10, true) => Icons.forward_10_rounded,
      (30, true) => Icons.forward_30_rounded,
      (5, false) => Icons.replay_5_rounded,
      (10, false) => Icons.replay_10_rounded,
      (30, false) => Icons.replay_30_rounded,
      _ => null,
    };
    if (builtIn != null) return Icon(builtIn, size: 28);
    return Stack(
      alignment: Alignment.center,
      children: [
        Icon(
          forward ? Icons.rotate_right_rounded : Icons.rotate_left_rounded,
          size: 28,
        ),
        Text(
          '$s',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: color,
            fontSize: 9,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }

  /// Whether the card has been empty, so the next one grows into place.
  bool _wasEmpty = false;

  /// The card's motion around [child], one tree whether it is shown or
  /// empty: arriving or leaving, it grows and shrinks rather than jumping.
  Widget _motion(Widget child) => ForkCardMotion(
    hide: _hide,
    slide: _slide,
    drop: _hideSpan * 0.5,
    child: AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<LibraryProvider>();
    final cs = Theme.of(context).colorScheme;
    final l = AppLocalizations.of(context)!;
    final casting = _cast.holdsCast && _cast.castingItemId != null;
    final loaded = casting || _player.hasBook;
    String? itemId;
    String? coverUrl;
    String? title;
    String? author;
    double progress = 0;
    double? left;
    // The Library grid's cover URL (400 wide), so the cover comes from the
    // disk cache the grid already filled, offline too.
    if (casting) {
      // Casting stops the local player: the card follows the cast.
      itemId = _cast.castingItemId;
      coverUrl = lib.getCoverUrl(itemId, width: 400);
      if (coverUrl == null || coverUrl.isEmpty)
        coverUrl = _cast.castingCoverUrl;
      title = _cast.castingTitle;
      author = _cast.castingAuthor;
      final total = _cast.castingDuration;
      if (total > 0) {
        final pos = _cast.castPosition.inMilliseconds / 1000;
        progress = pos / total;
        left = (total - pos).clamp(0, total).toDouble();
      }
    } else if (loaded) {
      itemId = _player.currentItemId;
      coverUrl = lib.getCoverUrl(itemId, width: 400);
      if (coverUrl == null || coverUrl.isEmpty) {
        coverUrl = _player.currentCoverUrl;
      }
      title = _player.currentTitle;
      author = _player.currentAuthor;
      final total = _player.totalDuration;
      if (total > 0) {
        final pos = _player.position.inMilliseconds / 1000;
        progress = pos / total;
        final speed = _speedAdjusted && _player.speed > 0 ? _player.speed : 1.0;
        left = (total - pos).clamp(0, total) / speed;
      }
    } else {
      final item = widget.frontItem();
      itemId = item?['id'] as String?;
      coverUrl = lib.getCoverUrl(itemId, width: 400);
      final meta = (item?['media'] as Map?)?['metadata'] as Map?;
      final episode = item?['recentEpisode'] as Map?;
      final episodeId = episode?['id'] as String?;
      if (itemId != null && episodeId != null) {
        // A podcast episode: its own progress and title, under the show's.
        progress = lib.getEpisodeProgress(itemId, episodeId);
        title = episode?['title'] as String?;
        author = meta?['title'] as String?;
      } else {
        progress = lib.getProgress(itemId);
        title = meta?['title'] as String?;
        author = meta?['authorName'] as String?;
      }
    }
    // Arriving or leaving, the card grows and shrinks rather than jumping.
    // The same tree either way, so an arriving card grows into place.
    if (itemId == null) {
      _wasEmpty = true;
      return _motion(const SizedBox(width: double.infinity));
    }

    final playing = casting
        ? _forkAudible(_player, _cast)
        : loaded && _player.isPlaying;
    final sub = [
      if (author != null && author.isNotEmpty) author,
      if (left != null) l.nowPlayingTimeLeft(formatHm(left)),
    ].join(' · ');
    final blank = ColoredBox(color: cs.surfaceContainerHighest);
    final cover = coverUrl == null || coverUrl.isEmpty
        ? blank
        : CachedNetworkImage(
            imageUrl: coverUrl,
            fit: BoxFit.cover,
            // At the cover's real pixel size: a smaller decode, stretched
            // up, read dimmer and softer than the flying cover it replaces
            // when the player lands.
            memCacheWidth: (48 * MediaQuery.devicePixelRatioOf(context)).ceil(),
            httpHeaders: lib.mediaHeaders,
            fadeInDuration: Duration.zero,
            fadeOutDuration: Duration.zero,
            useOldImageOnUrlChange: true,
            placeholder: (_, __) => blank,
            errorWidget: (_, __, ___) => ColoredBox(
              color: cs.surfaceContainerHighest,
              child: Icon(
                Icons.headphones_rounded,
                size: 20,
                color: cs.onSurfaceVariant,
              ),
            ),
          );
    final fg = cs.onSurface.withValues(alpha: 0.85);
    // Sharp at the full player's size, from the same cached file.
    _flightImage = coverUrl == null || coverUrl.isEmpty
        ? blank
        : CachedNetworkImage(
            imageUrl: coverUrl,
            fit: BoxFit.cover,
            memCacheWidth: 720,
            httpHeaders: lib.mediaHeaders,
            // Smoothed as it shrinks, so its thin lines match the card's
            // own cover rather than staying brighter until it lands.
            filterQuality: FilterQuality.medium,
            fadeInDuration: Duration.zero,
            fadeOutDuration: Duration.zero,
            placeholder: (_, __) => cover,
            errorWidget: (_, __, ___) => cover,
          );
    // A disabled skip button takes its tap, so it doesn't open the player.
    Widget skip(bool forward) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: IconButton(
        onPressed: !loaded
            ? null
            : casting
            ? () => forward
                  ? _cast.skipForward(_forward)
                  : _cast.skipBackward(_back)
            : () => forward
                  ? _player.skipForward(_forward)
                  : _player.skipBackward(_back),
        icon: _skipIcon(forward ? _forward : _back, forward, fg),
        color: fg,
        tooltip: forward ? l.skipForward : l.skipBack,
      ),
    );

    // Hiding, its room folds away, so the page's switchers drop with it.
    return _motion(
      _card(
        context,
        cs,
        l,
        title,
        sub,
        cover,
        fg,
        playing,
        casting,
        skip,
        progress,
      ),
    );
  }

  Widget _card(
    BuildContext context,
    ColorScheme cs,
    AppLocalizations l,
    String? title,
    String sub,
    Widget cover,
    Color fg,
    bool playing,
    bool casting,
    Widget Function(bool forward) skip,
    double progress,
  ) {
    final pill = NativeTabBar.floatingPill;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, _kCardGap, 12, _kCardGap),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // The Semantics below gives screen readers the tap and the swipes.
        excludeFromSemantics: true,
        onTap: _tap,
        onVerticalDragUpdate: _swipeUpdate,
        onVerticalDragEnd: (d) => _swipeEnd(d.primaryVelocity ?? 0),
        onVerticalDragCancel: () => _swipeEnd(0, cancelled: true),
        onHorizontalDragUpdate: _slideUpdate,
        onHorizontalDragEnd: (d) => _slideEnd(d.primaryVelocity ?? 0),
        onHorizontalDragCancel: () => _slideEnd(0, cancelled: true),
        child: Semantics(
          button: true,
          label: '${l.openNowPlayingTooltip}: ${title ?? ''}',
          onTap: widget.onOpen,
          customSemanticsActions: {
            const CustomSemanticsAction(label: _kHideAction): () =>
                ForkMiniPlayer.hidden.value = true,
            const CustomSemanticsAction(label: _kClearAction): _clear,
          },
          // A card growing into place is clipped to its own room, which
          // would cut the shadow and then show it whole at once: it comes
          // in as the card settles instead.
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: _wasEmpty ? 0 : 1, end: 1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 400),
            curve: const Interval(0.5, 1),
            builder: (context, shadow, content) => CustomPaint(
              painter: pill
                  ? ForkGlassShadow(ForkGlass.shadow(cs, shadow), radius: 10)
                  : null,
              child: content,
            ),
            child: Container(
              key: _cardKey,
              height: ForkMiniPlayer.height,
              clipBehavior: Clip.antiAlias,
              // The look of the pages' floating switchers (Library's
              // Library / Series / Authors bar), with an accent edge and the
              // card's squarer corners: [ForkGlass] beside Expressive's tab
              // pill, upstream's lighter frost without it.
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: cs.primary.withValues(alpha: pill ? 0.4 : 0.25),
                ),
              ),
              child: Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [
                  Positioned.fill(
                    child: BackdropFilter.grouped(
                      filter: ForkGlass.blur,
                      child: ColoredBox(
                        color: pill
                            ? ForkGlass.tint(cs)
                            : cs.surface.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      const SizedBox(width: 8),
                      ClipRRect(
                        key: _coverKey,
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(width: 48, height: 48, child: cover),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        // Large text stays on its two lines in the 64 dp card.
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.3,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: cs.onSurface,
                                ),
                              ),
                              if (sub.isNotEmpty)
                                Text(
                                  sub,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      skip(false),
                      Semantics(
                        button: true,
                        label: playing ? 'Pause' : 'Play',
                        child: GestureDetector(
                          // A 48 dp target around the 44 dp button.
                          behavior: HitTestBehavior.opaque,
                          onTap: casting
                              ? _cast.togglePlayPause
                              : widget.onPlayPause,
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: cs.onSurface,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 28,
                                color: cs.surface,
                              ),
                            ),
                          ),
                        ),
                      ),
                      skip(true),
                      const SizedBox(width: 4),
                    ],
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 3,
                    child: LinearProgressIndicator(
                      value: progress.clamp(0.0, 1.0),
                      color: cs.primary,
                      backgroundColor: cs.onSurface.withValues(alpha: 0.12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Screen reader actions for the card's swipes.
const _kHideAction = 'Hide player';
const _kClearAction = 'Clear and pause';

/// The mini player card's hide and sideways motion: [hide] (0 shown, 1
/// hidden) folds its room away as it fades and drops by [drop]; [slide]
/// moves it sideways in pixels as it fades. The tree keeps one shape at
/// rest and in motion: a wrapper added mid-swipe rebuilt the card's gesture
/// detector and dropped the finger after its first move.
class ForkCardMotion extends StatelessWidget {
  final Animation<double> hide;
  final Animation<double> slide;
  final double drop;
  final Widget child;

  const ForkCardMotion({
    super.key,
    required this.hide,
    required this.slide,
    required this.drop,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([hide, slide]),
    child: child,
    builder: (context, child) {
      final h = hide.value;
      final x = slide.value;
      final width = MediaQuery.sizeOf(context).width;
      return Align(
        alignment: Alignment.topCenter,
        heightFactor: 1 - h,
        child: Opacity(
          opacity: ((1 - h) * (1 - x.abs() / width)).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(x, drop * h),
            child: IgnorePointer(ignoring: h >= 1, child: child),
          ),
        ),
      );
    },
  );
}

/// How far the mini player rises over the page's bottom edge, frame by
/// frame as it slides in, out or away with the nav: what floating things
/// over the page ([ForkOverCard]) lift by. 0 while hidden, away or empty.
/// The page runs on behind the card, so its frosted glass shows the page,
/// as the floating switchers do.
final forkMiniPlayerClearance = ValueNotifier<double>(0);

/// The space above and below the mini player's card.
const _kCardGap = 6.0;

/// The card's whole room while it shows at all, else 0: what lists end
/// with ([forkCardRoom]) and the page's button rises by. It changes once
/// per show or hide, not every frame, so whole pages rebuild that rarely.
final _forkSettledRoom = ValueNotifier<double>(0);

/// The phone shell's Scaffold with the mini player over its pages: the
/// page gets [forkCardRoom], and floating snack bars, which Scaffold puts
/// over its floating button, rise over the card on an invisible one.
///
/// [onPageScroll], given while Material Expressive floats the tabs as a pill,
/// lets the page run under the pill and hears its scrolling, as upstream's
/// Scaffold does.
Widget forkShellScaffold({
  required Widget body,
  required Widget bottomNavigationBar,
  bool Function(ScrollNotification)? onPageScroll,
}) => ForkHeldInsets(
  child: BackdropGroup(
    // The card and the pages' switchers blur one shared copy of the page. The
    // tab pill takes its own, so they show through it as they slide under.
    child: Scaffold(
      extendBody: onPageScroll != null,
      body: ValueListenableBuilder<double>(
        valueListenable: _forkSettledRoom,
        child: onPageScroll == null
            ? body
            : NotificationListener<ScrollNotification>(
                onNotification: onPageScroll,
                child: body,
              ),
        builder: (_, room, body) => _ForkCardRoom(room: room, child: body!),
      ),
      bottomNavigationBar: bottomNavigationBar,
      floatingActionButton: const IgnorePointer(
        child: ExcludeSemantics(child: ForkOverCard(child: SizedBox(width: 1))),
      ),
      floatingActionButtonLocation: const _ForkOnNav(),
      floatingActionButtonAnimator: FloatingActionButtonAnimator.noAnimation,
    ),
  ),
);

/// The snack bar lift's place: straight on the nav, so its height is the
/// card's.
class _ForkOnNav extends FloatingActionButtonLocation {
  const _ForkOnNav();

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry geometry) => Offset(
    0,
    geometry.contentBottom - geometry.floatingActionButtonSize.height,
  );
}

/// How far a page's list keeps its last items up, clear of the mini player
/// floating over its bottom edge; 0 with none. Rebuilds the caller when the
/// card shows or hides.
double forkCardRoom(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_ForkCardRoom>()?.room ?? 0;

/// The floating tabs' room at the bottom of a page that runs on under them,
/// which its lists and floating things keep clear of. 0 when the tabs take
/// room of their own.
double forkTabsRoom(BuildContext context) =>
    NativeTabBar.overPage ? MediaQuery.paddingOf(context).bottom : 0;

class _ForkCardRoom extends InheritedWidget {
  final double room;

  const _ForkCardRoom({required this.room, required super.child});

  @override
  bool updateShouldNotify(_ForkCardRoom old) => room != old.room;
}

/// [child] with the mini player's rise ([forkMiniPlayerClearance]) added
/// below it: a floating thing anchored to the page's bottom edge moves up
/// with the card, frame by frame, rebuilding only this.
///
/// [inset] is the child's own margin from the page's bottom edge. The rise
/// gives that much back, so the gap over the card is the card's own
/// ([_kCardGap]), the same as the one between the card and the nav bar.
class ForkOverCard extends StatelessWidget {
  final Widget child;
  final double inset;

  const ForkOverCard({super.key, required this.child, this.inset = 0});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: forkMiniPlayerClearance,
    child: child,
    builder: (_, rise, child) => Padding(
      padding: EdgeInsets.only(bottom: rise > inset ? rise - inset : 0),
      child: child,
    ),
  );
}

/// The margin the floating switchers (Library's tabs, the Stats pills) keep
/// from the page's bottom edge, for [ForkOverCard.inset].
const forkSwitcherInset = 12.0;

/// A [Stack] whose bottom-anchored [Positioned] children ride over the
/// mini player ([ForkOverCard]); others are left alone. For a page's stack
/// of content and floating switchers, swapped in with one line.
///
/// With [hide] they slide away under the page's bottom edge and take no
/// touches (Library's switchers while its search box is open), and slide
/// back when it clears.
class ForkStackOverCard extends StatelessWidget {
  final List<Widget> children;
  final bool hide;

  const ForkStackOverCard({
    super.key,
    required this.children,
    this.hide = false,
  });

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      for (final c in children)
        if (c is Positioned && c.bottom != null && c.top == null)
          Positioned(
            key: c.key,
            left: c.left,
            right: c.right,
            bottom: c.bottom,
            width: c.width,
            height: c.height,
            child: AnimatedSlide(
              // In the child's own heights: enough to clear the edge.
              offset: hide ? const Offset(0, 4) : Offset.zero,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              child: IgnorePointer(
                ignoring: hide,
                child: ExcludeSemantics(
                  excluding: hide,
                  child: ForkOverCard(inset: forkSwitcherInset, child: c.child),
                ),
              ),
            ),
          )
        else
          c,
    ],
  );
}

/// [base], raised by the mini player's room: a page's button over the card.
/// It moves once per show or hide ([forkCardRoom]), animated by Scaffold.
FloatingActionButtonLocation forkAboveCard(
  BuildContext context,
  FloatingActionButtonLocation base,
) {
  final room = forkCardRoom(context);
  return room == 0 ? base : _ForkFabAbove(base, room);
}

class _ForkFabAbove extends FloatingActionButtonLocation {
  final FloatingActionButtonLocation base;
  final double room;

  const _ForkFabAbove(this.base, this.room);

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry geometry) =>
      base.getOffset(geometry) - Offset(0, room);

  // Equal while unchanged, so a rebuild doesn't animate the button.
  @override
  bool operator ==(Object other) =>
      other is _ForkFabAbove && other.base == base && other.room == room;

  @override
  int get hashCode => Object.hash(base, room);
}

/// Round the shell's bottom bar: calls [onGone] once Expressive's floating
/// pill gives way to the standard bar (Expressive off, E-ink on). Scrolling
/// shrinks the pill but hides that bar, and on most tabs nothing would bring
/// back a bar swapped in while the pill was shrunk.
class ForkPillWatch extends StatefulWidget {
  final bool floating;
  final VoidCallback onGone;
  final Widget child;

  const ForkPillWatch({
    super.key,
    required this.floating,
    required this.onGone,
    required this.child,
  });

  @override
  State<ForkPillWatch> createState() => _ForkPillWatchState();
}

class _ForkPillWatchState extends State<ForkPillWatch> {
  @override
  void didUpdateWidget(ForkPillWatch old) {
    super.didUpdateWidget(old);
    if (!old.floating || widget.floating) return;
    // After the frame: the reveal it moves rebuilds other widgets.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.floating) widget.onGone();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Fork: the phone shell's bottom layers, the mini player over the nav bar,
/// sliding away and back with [shown] (the nav's hide-on-scroll) whole,
/// not clipped. Only the bar takes room from the page, shrinking with
/// [shown] as upstream's clipped bar did; the card floats over the page's
/// bottom edge (pages clear it with [ForkOverCard] and [forkCardRoom]), and travels
/// its own height plus the bar's, so it slides over the bar on the way out.
class ForkBottomLayers extends MultiChildRenderObjectWidget {
  final Animation<double> shown;

  /// Hides the card alone, when the bar stays (Expressive's floating pill,
  /// which shrinks instead): the card slides down under the bar and off the
  /// screen, as the pages' switchers do. Null: the card goes with [shown].
  final Animation<double>? cardShown;

  ForkBottomLayers({
    super.key,
    required this.shown,
    this.cardShown,
    required Widget card,
    required Widget nav,
  }) : super(children: [nav, card]);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBottomLayers(shown, cardShown);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderBottomLayers)
        ..shown = shown
        ..cardShown = cardShown;
}

class _LayerData extends ContainerBoxParentData<RenderBox> {}

class _RenderBottomLayers extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LayerData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _LayerData> {
  _RenderBottomLayers(this._shown, this._cardShown);

  /// The room the card takes on screen at the last layout (one shell at a
  /// time), for `forkToastLift`.
  static double cardRoom = 0;

  Animation<double> _shown;
  set shown(Animation<double> value) {
    if (value == _shown) return;
    if (attached) _shown.removeListener(markNeedsLayout);
    _shown = value;
    if (attached) _shown.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  Animation<double>? _cardShown;
  set cardShown(Animation<double>? value) {
    if (value == _cardShown) return;
    if (attached) _cardShown?.removeListener(markNeedsLayout);
    _cardShown = value;
    if (attached) _cardShown?.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  RenderBox get _nav => firstChild!;
  RenderBox get _card => childAfter(_nav)!;

  /// Whether the card is too far slid away to take touches or be read out.
  bool _cardAway = false;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _shown.addListener(markNeedsLayout);
    _cardShown?.addListener(markNeedsLayout);
    // Moved here within a frame, after detach queued a reset: lay out again
    // so the pages get the card's room back.
    markNeedsLayout();
  }

  @override
  void detach() {
    _shown.removeListener(markNeedsLayout);
    _cardShown?.removeListener(markNeedsLayout);
    cardRoom = 0;
    _published = null;
    _publish();
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LayerData) child.parentData = _LayerData();
  }

  @override
  void performLayout() {
    final nav = _nav;
    final card = _card;
    final width = constraints.maxWidth;
    final inner = BoxConstraints(minWidth: width, maxWidth: width);
    nav.layout(inner, parentUsesSize: true);
    card.layout(inner, parentUsesSize: true);
    final v = _shown.value.clamp(0.0, 1.0);
    final c = (_cardShown?.value ?? v).clamp(0.0, 1.0);
    final m = card.size.height;
    final n = nav.size.height;
    // The card's top runs from the bar's top less its height down to the
    // screen's bottom edge; the bar's top is n * v above that edge.
    (card.parentData! as _LayerData).offset = Offset(0, n * v - (n + m) * c);
    (nav.parentData! as _LayerData).offset = Offset.zero;
    cardRoom = m * c;
    size = constraints.constrain(Size(width, n * v));
    final away = _cardShown != null && c < 0.5;
    if (away != _cardAway) {
      _cardAway = away;
      markNeedsSemanticsUpdate();
    }
    final room = (rise: m * c, shows: m > 0);
    if (room != _published) {
      _published = room;
      _publish();
    }
  }

  /// The card's room as [forkMiniPlayerClearance] and [_forkSettledRoom]
  /// last had it from this layout.
  ({double rise, bool shows})? _published;

  /// Hands the room to the pages after the frame: they rebuild on it, which
  /// layout can't start. Read then, so a detach and re-attach within one
  /// frame end on the room the card has, not 0.
  void _publish() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final room = attached ? _published : null;
    forkMiniPlayerClearance.value = room?.rise ?? 0;
    // Straight to the whole card as it starts to grow, not through every
    // height on the way.
    _forkSettledRoom.value = room?.shows == true
        ? ForkMiniPlayer.height + 2 * _kCardGap
        : 0;
  });

  // The card sits above this box, over the page: it takes touches there.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!hitTestChildren(result, position: position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = _cardShown?.value;
    if (c == null) return defaultPaint(context, offset);
    // Under the bar, so it slides away beneath it.
    if (c > 0.02) {
      context.paintChild(
        _card,
        offset + (_card.parentData! as _LayerData).offset,
      );
    }
    context.paintChild(_nav, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_cardShown == null) {
      return defaultHitTestChildren(result, position: position);
    }
    // The bar is on top; the card takes touches only while mostly shown.
    if (_hitChild(_nav, result, position)) return true;
    return !_cardAway && _hitChild(_card, result, position);
  }

  bool _hitChild(RenderBox child, BoxHitTestResult result, Offset position) =>
      result.addWithPaintOffset(
        offset: (child.parentData! as _LayerData).offset,
        position: position,
        hitTest: (result, p) => child.hitTest(result, position: p),
      );

  // A card slid away isn't read out.
  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(_nav);
    if (!_cardAway) visitor(_card);
  }
}
