import 'package:flutter/material.dart';

import '../../services/fork/cover_sight.dart';
import '../../services/player_settings.dart';
import '../../services/server_backend.dart';

/// Audiobookshelf keeps upstream's covers: shown at once, newest asked first.
bool get forkFadeCovers => ServerBackend.active.isBookOrbit;

/// A grid cover that fades in over its placeholder when it had to load, and
/// is simply there when it was already in memory.
///
/// `CachedNetworkImage`'s own fade draws the cover and its placeholder each
/// through an extra layer for a second. Here the image is painted with the
/// opacity itself, so a fade costs a repaint of its tile and nothing more.
class ForkFadingCover extends StatelessWidget {
  final ImageProvider image;

  /// The address [image] downloads from, so covers on screen go first.
  final String? url;
  final BoxFit fit;

  /// Shown until the cover arrives, and under it while it fades.
  final Widget? placeholder;

  /// Shown when the cover can't be loaded.
  final Widget error;

  /// Painted over the image's own pixels.
  final Color? tint;
  final bool fade;

  const ForkFadingCover({
    super.key,
    required this.image,
    this.url,
    required this.fit,
    this.placeholder,
    required this.error,
    this.tint,
    this.fade = true,
  });

  /// As long as the covers inside an opened list take.
  static const duration = Duration(milliseconds: 500);

  @override
  Widget build(BuildContext context) =>
      _FadingCover(key: ValueKey(image), cover: this);
}

class _FadingCover extends StatefulWidget {
  final ForkFadingCover cover;
  const _FadingCover({super.key, required this.cover});

  @override
  State<_FadingCover> createState() => _FadingCoverState();
}

class _FadingCoverState extends State<_FadingCover>
    with SingleTickerProviderStateMixin
    implements WaitingCover {
  late final _fade =
      AnimationController(vsync: this, duration: ForkFadingCover.duration)
        ..addStatusListener(_onStatus);
  late final _opacity = _fade.drive(CurveTween(curve: Curves.easeInOut));
  bool _arrived = false;
  bool _fading = false;

  @override
  String get url => widget.cover.url ?? '';
  @override
  bool showing = true;

  @override
  void initState() {
    super.initState();
    if (widget.cover.url != null) CoverSight.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    showing = TickerMode.valuesOf(context).enabled && Visibility.of(context);
    // A hidden tab stops the fade, which would play out on the way back.
    if (!showing && _fading) {
      _fading = false;
      _fade.value = 1;
    }
  }

  @override
  void dispose() {
    CoverSight.remove(this);
    _fade.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    // The placeholder goes once the cover hides it.
    if (_fading && status.isCompleted) setState(() => _fading = false);
  }

  void _arrive(BuildContext context, bool fromMemory) {
    _arrived = true;
    CoverSight.remove(this);
    if (fromMemory ||
        !widget.cover.fade ||
        !showing ||
        PlayerSettings.einkMode ||
        MediaQuery.disableAnimationsOf(context)) {
      _fade.value = 1;
    } else {
      _fading = true;
      _fade.forward();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cover = widget.cover;
    return Image(
      image: cover.image,
      fit: cover.fit,
      filterQuality: FilterQuality.low,
      color: cover.tint,
      colorBlendMode: cover.tint == null ? null : BlendMode.srcATop,
      opacity: _opacity,
      frameBuilder: (context, image, frame, fromMemory) {
        final placeholder = cover.placeholder ?? const SizedBox.shrink();
        if (frame == null && !fromMemory) return placeholder;
        if (!_arrived) _arrive(context, fromMemory);
        return Stack(
          fit: StackFit.expand,
          children: [
            _fading ? placeholder : const SizedBox.shrink(),
            image,
          ],
        );
      },
      errorBuilder: (_, __, ___) {
        CoverSight.remove(this);
        return cover.error;
      },
    );
  }
}
