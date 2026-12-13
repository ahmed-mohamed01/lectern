// Fork-owned: haptic feedback and its settings (Fork settings > Haptics).
// Every vibration in the app goes through here: the fork's own by name
// ([ForkHaptics.toggle], [ForkHaptics.segmentTick], ...), and upstream's and
// Flutter's own `HapticFeedback` calls through [ForkHapticsBinding], which
// catches them on their way to the engine. See FORK_NOTES.md.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widgets/fork/reader_route.dart' show ForkTapOrigin;

/// How strong touch feedback is. [standard] plays Android's own effect for
/// each action, as the system's controls do; [light] and [strong] scale it
/// on phones that can.
enum ForkHapticLevel { light, standard, strong }

/// What a haptic is for, named after Android's `HapticFeedbackConstants`.
enum ForkHapticKind {
  /// A selection or picker tick (CLOCK_TICK).
  tick,

  /// Picking one of a set of choices, such as a segmented button
  /// (SEGMENT_TICK, Android 14).
  segmentTick,

  /// A very frequent tick, such as a slider step or scrolling
  /// (SEGMENT_FREQUENT_TICK, Android 14).
  frequentTick,

  /// A switch turned on or off (TOGGLE_ON / TOGGLE_OFF, Android 14).
  toggleOn,
  toggleOff,

  /// A gesture passing the point where letting go acts, such as a swipe
  /// that dismisses (GESTURE_THRESHOLD_ACTIVATE, Android 14), and going
  /// back under it (GESTURE_THRESHOLD_DEACTIVATE).
  threshold,
  thresholdOff,

  /// A virtual key press (VIRTUAL_KEY).
  click,
  keyboardTap,
  contextClick,
  longPress,
  confirm,
  reject,
}

class ForkHaptics {
  ForkHaptics._();

  static const _channel = MethodChannel('com.absorb.fork_haptics');
  static const _enabledKey = 'fork_haptics_enabled';
  static const _levelKey = 'fork_haptics_level';
  static const _homeTicksKey = 'fork_haptics_home_ticks';
  static const _edgeBumpKey = 'fork_haptics_edge_bump';
  static const _tapsKey = 'fork_haptics_taps';
  static const _libraryTicksKey = 'fork_haptics_library_ticks';

  /// Any vibration at all, the app's and upstream's.
  static bool enabled = true;
  static ForkHapticLevel level = ForkHapticLevel.standard;

  /// A tick as Home's currently reading shelf scrolls.
  static bool homeTicks = true;

  /// A tick as the Library scrolls. Off unless picked in its sort sheet.
  static bool libraryTicks = false;

  /// A key press on taps: buttons, tabs, list rows, the navigation bar.
  static bool taps = true;

  /// A tap when a flung list runs into its end.
  static bool edgeBump = true;

  /// Device-wide, not per server: read once at start.
  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    enabled = p.getBool(_enabledKey) ?? true;
    level =
        ForkHapticLevel.values.asNameMap()[p.getString(_levelKey)] ??
        ForkHapticLevel.standard;
    homeTicks = p.getBool(_homeTicksKey) ?? true;
    edgeBump = p.getBool(_edgeBumpKey) ?? true;
    taps = p.getBool(_tapsKey) ?? true;
    libraryTicks = p.getBool(_libraryTicksKey) ?? false;
  }

  static Future<void> setEnabled(bool v) async {
    enabled = v;
    await (await SharedPreferences.getInstance()).setBool(_enabledKey, v);
  }

  static Future<void> setLevel(ForkHapticLevel v) async {
    level = v;
    await (await SharedPreferences.getInstance()).setString(_levelKey, v.name);
  }

  static Future<void> setHomeTicks(bool v) async {
    homeTicks = v;
    await (await SharedPreferences.getInstance()).setBool(_homeTicksKey, v);
  }

  static Future<void> setLibraryTicks(bool v) async {
    libraryTicks = v;
    await (await SharedPreferences.getInstance()).setBool(_libraryTicksKey, v);
  }

  static Future<void> setTaps(bool v) async {
    taps = v;
    await (await SharedPreferences.getInstance()).setBool(_tapsKey, v);
  }

  static Future<void> setEdgeBump(bool v) async {
    edgeBump = v;
    await (await SharedPreferences.getInstance()).setBool(_edgeBumpKey, v);
  }

  /// Whether this phone can play Light and Strong; where it can't, they
  /// play as Standard. Null off Android or when the answer didn't come.
  static Future<bool?> levelsSupported() async {
    if (!_android) return null;
    try {
      return await _channel.invokeMethod<bool>('levelsSupported');
    } catch (_) {
      return null;
    }
  }

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void toggle(bool on) =>
      play(on ? ForkHapticKind.toggleOn : ForkHapticKind.toggleOff);
  static void segmentTick() => play(ForkHapticKind.segmentTick);
  static void frequentTick() => play(ForkHapticKind.frequentTick);
  static void threshold() => play(ForkHapticKind.threshold);
  static void click() => play(ForkHapticKind.click);

  /// A tap's key press. Material's buttons, tabs, list rows and navigation
  /// bar ask for Android's tap sound on every tap (`Feedback.forTap`);
  /// [ForkHapticsBinding] plays this beside it. Custom tap targets call it
  /// themselves.
  ///
  /// The press waits for the rest of the tap's handler: when that plays
  /// something more specific (a switch's on or off, a choice's tick), that
  /// plays instead, as Android's own switches and pickers do.
  static void tap() {
    if (!taps || !enabled || _tapPending) return;
    _tapPending = true;
    scheduleMicrotask(() {
      if (!_tapPending) return;
      _tapPending = false;
      play(ForkHapticKind.click);
    });
  }

  static bool _tapPending = false;

  static DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  @visibleForTesting
  static void debugReset() {
    _last = DateTime.fromMillisecondsSinceEpoch(0);
    _tapPending = false;
  }

  static bool _take() {
    final now = DateTime.now();
    if (now.difference(_last) < const Duration(milliseconds: 50)) return false;
    _last = now;
    return true;
  }

  /// Plays [kind] at the chosen level, or nothing when haptics are off.
  /// One gesture plays one haptic: a second within 50 ms is dropped, and a
  /// tap's waiting press gives way to this one.
  static void play(ForkHapticKind kind) {
    if (kind != ForkHapticKind.click) _tapPending = false;
    if (!enabled || !_take()) return;
    if (_android) {
      unawaited(
        _channel
            .invokeMethod<void>('play', {
              'kind': kind.name,
              'level': level.name,
            })
            .catchError((_) {}),
      );
      return;
    }
    // Elsewhere, the nearest of Flutter's own. Its message reaches
    // [passFlutterHaptic] before this returns; [_playing] lets it through
    // the 50 ms gate this call already took.
    _playing = true;
    try {
      _playFlutter(kind);
    } finally {
      _playing = false;
    }
  }

  static bool _playing = false;

  static void _playFlutter(ForkHapticKind kind) {
    unawaited(switch (kind) {
      ForkHapticKind.tick ||
      ForkHapticKind.segmentTick ||
      ForkHapticKind.frequentTick ||
      ForkHapticKind.toggleOn ||
      ForkHapticKind.toggleOff => HapticFeedback.selectionClick(),
      ForkHapticKind.threshold ||
      ForkHapticKind.keyboardTap => HapticFeedback.mediumImpact(),
      ForkHapticKind.thresholdOff => HapticFeedback.selectionClick(),
      ForkHapticKind.contextClick => HapticFeedback.heavyImpact(),
      ForkHapticKind.longPress => HapticFeedback.vibrate(),
      ForkHapticKind.confirm => HapticFeedback.successNotification(),
      ForkHapticKind.reject => HapticFeedback.errorNotification(),
      ForkHapticKind.click => HapticFeedback.lightImpact(),
    });
  }

  /// Flutter's `HapticFeedback` type (the engine message's argument) as the
  /// Android action the engine plays for it.
  static ForkHapticKind kindOfFlutterType(String? type) => switch (type) {
    'HapticFeedbackType.lightImpact' => ForkHapticKind.click,
    'HapticFeedbackType.mediumImpact' => ForkHapticKind.keyboardTap,
    'HapticFeedbackType.heavyImpact' => ForkHapticKind.contextClick,
    // The engine plays CLOCK_TICK, which Pixels hardly play at all.
    'HapticFeedbackType.selectionClick' => ForkHapticKind.segmentTick,
    'HapticFeedbackType.successNotification' => ForkHapticKind.confirm,
    'HapticFeedbackType.warningNotification' ||
    'HapticFeedbackType.errorNotification' => ForkHapticKind.reject,
    _ => ForkHapticKind.longPress,
  };

  /// Whether a `HapticFeedback.vibrate` message to the engine goes on as it
  /// is: only off Android. On Android it is dropped (haptics off) or played
  /// here as the same action at the chosen level.
  static bool passFlutterHaptic(String? type) {
    if (!enabled) return false;
    if (!_android) return _playing || _take();
    play(kindOfFlutterType(type));
    return false;
  }
}

/// A swipe's threshold haptics, as Android plays them: one when the finger
/// carries the swipe past the point where letting go acts, another when it
/// goes back under, and one on letting go of a quick flick that acts
/// without ever having crossed.
class ForkSwipeThreshold {
  bool _armed = false;

  /// Follows the swipe; [armed] says whether letting go now would act.
  void update(bool armed) {
    if (armed == _armed) return;
    _armed = armed;
    ForkHaptics.play(
      armed ? ForkHapticKind.threshold : ForkHapticKind.thresholdOff,
    );
  }

  /// Ends the swipe; [acts] says whether letting go did act.
  void release(bool acts) {
    if (acts && !_armed) ForkHaptics.threshold();
    _armed = false;
  }
}

/// The app's binding: Flutter's own, with every `HapticFeedback` call sent
/// through [ForkHaptics.passFlutterHaptic], so upstream's and the
/// framework's vibrations follow the Haptics settings too. Being the app's
/// one binding, it also notes the button under each tap ([ForkTapOrigin]).
class ForkHapticsBinding extends WidgetsFlutterBinding {
  static bool _made = false;

  static WidgetsBinding ensureInitialized() {
    if (!_made) {
      _made = true;
      ForkHapticsBinding();
    }
    return WidgetsBinding.instance;
  }

  @override
  BinaryMessenger createBinaryMessenger() =>
      _HapticsMessenger(super.createBinaryMessenger());

  /// Notes the button each tap lands on, so a book can open out of its
  /// Read button and close back into it.
  @override
  void dispatchEvent(PointerEvent event, HitTestResult? hitTestResult) {
    if (event is PointerDownEvent && hitTestResult != null) {
      ForkTapOrigin.note(hitTestResult);
    }
    super.dispatchEvent(event, hitTestResult);
  }
}

class _HapticsMessenger implements BinaryMessenger {
  _HapticsMessenger(this._inner);

  final BinaryMessenger _inner;
  static const _codec = JSONMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == 'flutter/platform' && message != null) {
      try {
        final call = _codec.decodeMethodCall(message);
        if (call.method == 'SystemSound.play' &&
            call.arguments == 'SystemSoundType.click') {
          ForkHaptics.tap();
        }
        if (call.method == 'HapticFeedback.vibrate' &&
            !ForkHaptics.passFlutterHaptic(call.arguments as String?)) {
          return Future.value(_codec.encodeSuccessEnvelope(null));
        }
      } catch (_) {
        // Not a method call this needs to read; it goes on as it is.
      }
    }
    return _inner.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      _inner.setMessageHandler(channel, handler);

  @override
  // ignore: deprecated_member_use
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) =>
      // ignore: deprecated_member_use
      _inner.handlePlatformMessage(channel, data, callback);
}
