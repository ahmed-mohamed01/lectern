// Fork-owned: the app's theme in BookOrbit's model (bo_theme.dart), kept per
// account, painted by main.dart's hooks and backdrop.dart, and synced both ways
// with the account's BookOrbit theme. See FORK_NOTES.md.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:fork_assets/fork_assets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../main.dart' show applyThemeMode, flatNotifier, themeNotifier;
import '../../api_service.dart';
import '../../player_settings.dart';
import '../../scoped_prefs.dart';
import '../../user_account_service.dart';
import '../account_backend.dart';
import 'bo_palette.dart';
import 'bo_theme.dart';
import '../corner_style.dart';
import 'corners.dart';
import 'fork_styles.dart';
import 'surface_controls.dart';

export 'corners.dart' show ForkCorners;

/// The theme as the app wears it.
@immutable
class ForkThemeState {
  final BoThemePrefs prefs;

  /// Absorb's own "From cover": the accent follows the playing book. The
  /// account's accent is kept, and is what BookOrbit sees.
  final bool fromCover;

  /// Whether this theme follows the account's BookOrbit theme and writes
  /// changes back to it.
  final bool followBookOrbit;

  /// An Absorb-only background (absorbOnlyBackgrounds) drawn in place of
  /// [prefs]' own, which holds the stand-in BookOrbit sees. Null for none.
  final String? absorbBackground;

  /// The Absorb theme: upstream Absorb's own look (its App colour, glow and
  /// type), with the BookOrbit theme set aside. [prefs] still follows the
  /// account, so BookOrbit keeps its theme and picking any other theme here
  /// brings it back.
  final bool absorbLook;

  /// The heading type (forkTypes), kept on this device: BookOrbit has no font
  /// setting. Null wears the style's own (Fraunces in BookOrbit, the phone's
  /// font in Nostalgia).
  final String? type;

  /// An exact accent a Style brought (ForkStyle.tint), drawn in place of the
  /// account's nearest one and kept on this device. Picking an accent, or a
  /// different accent from BookOrbit, drops it; the sliders keep it.
  final Color? tint;

  const ForkThemeState({
    required this.prefs,
    this.fromCover = false,
    this.followBookOrbit = true,
    this.absorbBackground,
    this.absorbLook = false,
    this.type,
    this.tint,
  });

  ForkThemeState copyWith({
    BoThemePrefs? prefs,
    bool? fromCover,
    bool? followBookOrbit,
    String? Function()? absorbBackground,
    bool? absorbLook,
    String? Function()? type,
    Color? Function()? tint,
  }) => ForkThemeState(
    prefs: prefs ?? this.prefs,
    fromCover: fromCover ?? this.fromCover,
    followBookOrbit: followBookOrbit ?? this.followBookOrbit,
    absorbBackground: absorbBackground != null ? absorbBackground() : this.absorbBackground,
    absorbLook: absorbLook ?? this.absorbLook,
    type: type != null ? type() : this.type,
    tint: tint != null ? tint() : this.tint,
  );

  /// The background the app draws. Nostalgia draws none, as in BookOrbit.
  String get background => absorbBackground != null && !prefs.isNostalgia ? absorbBackground! : prefs.appliedBackground;

  /// The background the picker marks: the Absorb-only one, or the account's.
  String get pickedBackground => absorbBackground ?? prefs.background;

  /// The template this theme is, or null when it is Custom or the Absorb
  /// theme. Absorb-only parts in use make it Custom.
  BoThemeTemplate? get template =>
      absorbLook || fromCover || type != null || tint != null || (absorbBackground != null && !prefs.isNostalgia)
      ? null
      : boThemeTemplates.where((t) => t.matches(prefs)).firstOrNull;

  /// The Style this theme is, or null.
  ForkStyle? get style => absorbLook || fromCover
      ? null
      : forkStyles
            .where(
              (st) =>
                  st.template.matches(prefs) &&
                  st.absorbBackground == absorbBackground &&
                  st.type == type &&
                  st.tint == tint,
            )
            .firstOrNull;

  /// The type pairing worn, or null for the phone's own font.
  ForkType? get wornType => absorbLook
      ? null
      : type != null
      ? forkTypeById[type]
      : forkOwnType(prefs);

  @override
  bool operator ==(Object other) =>
      other is ForkThemeState &&
      other.prefs == prefs &&
      other.fromCover == fromCover &&
      other.followBookOrbit == followBookOrbit &&
      other.absorbBackground == absorbBackground &&
      other.absorbLook == absorbLook &&
      other.type == type &&
      other.tint == tint;

  @override
  int get hashCode => Object.hash(prefs, fromCover, followBookOrbit, absorbBackground, absorbLook, type, tint);
}

/// A theme the user saved from the Custom sheet, kept on this device for the
/// account. Its mode is left out: the mode stays Absorb's own setting.
@immutable
class ForkSavedTheme {
  final String name;
  final BoThemePrefs prefs;
  final bool fromCover;
  final String? absorbBackground;
  final String? type;
  final Color? tint;

  const ForkSavedTheme({
    required this.name,
    required this.prefs,
    this.fromCover = false,
    this.absorbBackground,
    this.type,
    this.tint,
  });

  ForkSavedTheme.of(String name, ForkThemeState s)
    : this(
        name: name,
        prefs: s.prefs,
        fromCover: s.fromCover,
        absorbBackground: s.absorbBackground,
        type: s.type,
        tint: s.tint,
      );

  /// The theme as worn, with the mode of [p].
  ForkThemeState stateWith(BoThemePrefs p) => ForkThemeState(
    prefs: prefs.copyWith(theme: p.theme),
    fromCover: fromCover,
    absorbBackground: absorbBackground,
    type: type,
    tint: tint,
  );

  /// Whether [s] wears this theme, whatever its mode.
  bool matches(ForkThemeState s) =>
      !s.absorbLook &&
      s.fromCover == fromCover &&
      s.absorbBackground == absorbBackground &&
      s.type == type &&
      s.tint == tint &&
      s.prefs == prefs.copyWith(theme: s.prefs.theme);

  ForkSavedTheme renamed(String to) => ForkSavedTheme(
    name: to,
    prefs: prefs,
    fromCover: fromCover,
    absorbBackground: absorbBackground,
    type: type,
    tint: tint,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'prefs': prefs.toJson(),
    'fromCover': fromCover,
    if (absorbBackground != null) 'absorbBackground': absorbBackground,
    if (type != null) 'type': type,
    if (tint != null) 'tint': tint!.toARGB32(),
  };

  static ForkSavedTheme? fromJson(Object? raw) {
    if (raw is! Map || raw['name'] is! String) return null;
    final prefs = BoThemePrefs.fromJson(raw['prefs']);
    final own = raw['absorbBackground'];
    final type = raw['type'];
    final tint = raw['tint'];
    return ForkSavedTheme(
      name: raw['name'] as String,
      prefs: prefs,
      fromCover: raw['fromCover'] == true,
      // Only an Absorb-only background whose stand-in the prefs hold.
      absorbBackground: own is String && absorbOnlyBackgrounds[own] == prefs.background ? own : null,
      type: forkKnownType(type),
      tint: tint is int ? Color(tint) : null,
    );
  }
}

enum ForkThemeSyncStatus {
  /// Not signed in to BookOrbit: the theme is this device's alone.
  offServer,

  /// Reading or writing the account's theme.
  working,

  /// The app and the account wear the same theme.
  synced,

  /// The account keeps its theme in the browser ("This device only").
  accountDeviceOnly,

  /// The last read or write failed.
  failed,
}

class ForkTheme {
  ForkTheme._();

  static const _prefsKey = 'forkThemePrefs';
  static const _fromCoverKey = 'forkThemeFromCover';
  static const _followKey = 'forkThemeFollowBookOrbit';
  static const _absorbBackgroundKey = 'forkThemeAbsorbBackground';
  static const _unsentKey = 'forkThemeUnsent';
  static const _absorbLookKey = 'forkThemeAbsorbLook';
  static const _savedKey = 'forkThemeSaved';
  static const _typeKey = 'forkThemeType';
  static const _tintKey = 'forkThemeTint';

  /// The themes saved from the Custom sheet, oldest first.
  static final ValueNotifier<List<ForkSavedTheme>> saved = ValueNotifier(const []);

  /// The saved theme being worn, if any.
  static ForkSavedTheme? get wornSaved => saved.value.where((t) => t.matches(notifier.value)).firstOrNull;

  /// The server keys changed here and not yet saved to BookOrbit. Kept per
  /// account, so a change made offline or just before the app closed is sent
  /// later instead of being replaced by the server's older theme.
  static Set<String> _unsent = {};

  /// What a BookOrbit account wears until it picks a theme: the BookOrbit
  /// style, on this device alone. Following the account's BookOrbit theme is
  /// opt-in. An Audiobookshelf account starts on upstream's own look ([load]).
  static ForkThemeState get initial {
    final st = forkStyles.first;
    return ForkThemeState(
      prefs: st.template.applyTo(BoThemePrefs.defaults),
      absorbBackground: st.absorbBackground,
      type: st.type,
      tint: st.tint,
      followBookOrbit: false,
    );
  }

  /// Whether the account has a theme of its own saved. [_absorbLookKey] says
  /// so: the first change saves every part ([_wear]), and so did any pick
  /// made while the Absorb look was the default.
  static bool _chosen = false;

  static final ValueNotifier<ForkThemeState> notifier = ValueNotifier(initial);

  static final ValueNotifier<ForkThemeSyncStatus> status = ValueNotifier(ForkThemeSyncStatus.offServer);

  static BoThemePrefs get prefs => notifier.value.prefs;

  /// Called just before a change the user made, while the screen still shows
  /// the old theme (theme_reveal.dart takes its snapshot here).
  static VoidCallback? beforeChange;

  /// The Themes sheet replaces upstream's App colour and background intensity
  /// controls in Appearance, except under the Absorb theme, which is them.
  static bool get replacesUpstreamColor => !notifier.value.absorbLook;

  static bool get absorbLook => notifier.value.absorbLook;

  /// Upstream's schemes as main.dart last built them, for the Absorb tile.
  static ({ColorScheme light, ColorScheme dark})? _upstream;

  static ColorScheme? upstreamScheme(Brightness b) => b == Brightness.dark ? _upstream?.dark : _upstream?.light;

  static final Map<Brightness, BoPalette> _palettes = {};

  /// The palette main.dart last built for [b], for the backdrop to paint.
  static BoPalette paletteFor(Brightness b) => _palettes[b] ?? BoPalette.resolve(prefs, b);

  /// Reads the signed-in account's saved theme (ForkSettings.load runs it).
  static Future<void> load() async {
    // The account is changing: a send queued for the last one must not carry
    // this one's theme. Its changes stay marked unsent in its own prefs.
    ForkThemeSync._cancelQueued();
    // Saves still queued for the last account land in its scope first.
    await pendingSaves;
    _unsent = {...await ScopedPrefs.getStringList(_unsentKey)};
    // The mode is Absorb's own setting, read before this.
    final mode = _modeId(await PlayerSettings.getThemeMode());
    final follow = await ScopedPrefs.getBool(_followKey);
    final absorbLook = await ScopedPrefs.getBool(_absorbLookKey);
    _chosen = absorbLook != null;
    if (!_chosen) {
      // A change left from when following was the default would go over
      // BookOrbit's theme once synced. One made while following by choice is
      // still owed.
      if (follow != true) {
        if (_unsent.isNotEmpty) _save(_unsentKey, null);
        _unsent = {};
      }
      saved.value = await _readSaved();
      final fresh = initial;
      notifier.value = fresh.copyWith(
        prefs: fresh.prefs.copyWith(theme: mode),
        followBookOrbit: follow,
        absorbLook: await forkOnAudiobookshelf(),
      );
      return;
    }
    final raw = await ScopedPrefs.getString(_prefsKey);
    Object? json;
    if (raw != null) {
      try {
        json = jsonDecode(raw);
      } catch (_) {}
    }
    final p = BoThemePrefs.fromJson(json).copyWith(theme: mode);
    final own = await ScopedPrefs.getString(_absorbBackgroundKey);
    final type = await ScopedPrefs.getString(_typeKey);
    final tint = int.tryParse(await ScopedPrefs.getString(_tintKey) ?? '');
    saved.value = await _readSaved();
    notifier.value = ForkThemeState(
      prefs: p,
      fromCover: await ScopedPrefs.getBool(_fromCoverKey) ?? false,
      // Themes picked while following was the default keep following.
      followBookOrbit: follow ?? true,
      absorbBackground: absorbOnlyBackgrounds[own] == p.background ? own : null,
      absorbLook: absorbLook!,
      type: forkKnownType(type),
      tint: tint == null ? null : Color(tint),
    );
  }

  static String _modeId(String absorbMode) => switch (absorbMode) {
    'light' => 'light',
    'system' => 'system',
    _ => 'dark',
  };

  /// The mode Absorb wears now, as the mode pickers name it.
  static String get shownMode => switch (themeNotifier.value) {
    ThemeMode.light => 'light',
    ThemeMode.system => 'system',
    ThemeMode.dark => 'dark',
  };

  static Future<void> _saving = Future.value();

  /// Saves still being written, in the order they were made.
  @visibleForTesting
  static Future<void> get pendingSaves => _saving;

  /// Saves [value] (null removes it) under [key] for the account signed in
  /// now. Saves run one after another, so a quick back and forth can't leave
  /// the older value saved, and one made before an account switch can't land
  /// in the next account.
  static void _save(String key, Object? value) {
    final scoped = ScopedPrefs.keyForScope(UserAccountService().activeScopeKey, key);
    _saving = _saving
        .then((_) async {
          final store = await SharedPreferences.getInstance();
          await switch (value) {
            null => store.remove(scoped),
            final bool v => store.setBool(scoped, v),
            final String v => store.setString(scoped, v),
            final List<String> v => store.setStringList(scoped, v),
            _ => throw ArgumentError.value(value, 'value'),
          };
        })
        .catchError((Object e) => debugPrint('[ForkTheme] save failed: $e'));
  }

  /// Wears [next] in one step: one reveal, one rebuild, the changed parts
  /// saved, the mode applied and the BookOrbit parts sent. A theme from the
  /// server ([fromServer]) is neither revealed nor sent back.
  static void _wear(ForkThemeState next, {bool reveal = true, bool fromServer = false}) {
    final now = notifier.value;
    if (next == now) return;
    if (reveal && !fromServer) beforeChange?.call();
    if (!fromServer) _markUnsent(now.prefs, next.prefs);
    notifier.value = next;
    // The first change saves every part, so none is left to [initial].
    final all = !_chosen;
    _chosen = true;
    if (all || next.prefs != now.prefs) _save(_prefsKey, jsonEncode(next.prefs.toJson()));
    if (all || next.fromCover != now.fromCover) _save(_fromCoverKey, next.fromCover);
    if (all || next.absorbBackground != now.absorbBackground) _save(_absorbBackgroundKey, next.absorbBackground);
    if (all || next.absorbLook != now.absorbLook) _save(_absorbLookKey, next.absorbLook);
    if (all || next.type != now.type) _save(_typeKey, next.type);
    if (all || next.tint != now.tint) _save(_tintKey, next.tint?.toARGB32().toString());
    if (all) _save(_followKey, next.followBookOrbit);
    _applyMode(next.prefs.theme);
    if (!fromServer && next.prefs != now.prefs) ForkThemeSync.schedulePush();
  }

  /// Changes the theme from Absorb's own pickers, and sends it to BookOrbit.
  /// [reveal] plays the reveal (sliders don't). A pick ([mode] false) is a
  /// BookOrbit theme again, even one that matches the hidden prefs under the
  /// Absorb theme; a mode change keeps the theme that is worn.
  static void update(BoThemePrefs Function(BoThemePrefs p) change, {bool reveal = true, bool mode = false}) {
    final s = notifier.value;
    final next = change(s.prefs);
    _wear(
      // A new accent ends a Style's exact tint, which stood in for the old one.
      s.copyWith(prefs: next, absorbLook: mode ? null : false, tint: next.accent == s.prefs.accent ? null : () => null),
      reveal: reveal,
    );
  }

  /// Theme > Corners: a BookOrbit radius id (sent like any pick) or
  /// [forkAbsorbCornersId] for upstream's corners (kept on this device).
  /// Unlike other picks it keeps the Absorb theme worn.
  static void setCorners(String id) {
    final s = notifier.value;
    if (id == forkCornersShown(ForkCorners.style.value, s.prefs.radius)) return;
    beforeChange?.call();
    final absorb = id == forkAbsorbCornersId;
    ForkCorners.set(absorb ? ForkCornerStyle.absorb : ForkCornerStyle.theme);
    if (!absorb) _wear(s.copyWith(prefs: s.prefs.copyWith(radius: id)), reveal: false);
  }

  /// Picks accent [id], which ends From cover.
  static void setAccent(String id) {
    final s = notifier.value;
    _wear(
      s.copyWith(
        prefs: s.prefs.copyWith(accent: id),
        fromCover: false,
        absorbLook: false,
        tint: () => null,
      ),
    );
  }

  static void setFromCover(bool value) => _wear(notifier.value.copyWith(fromCover: value, absorbLook: false));

  /// Picks background [id]. An Absorb-only one is drawn here while its
  /// stand-in goes to BookOrbit.
  static void setBackground(String id) {
    final s = notifier.value;
    _wear(
      s.copyWith(
        prefs: s.prefs.copyWith(background: absorbOnlyBackgrounds[id] ?? id),
        absorbBackground: () => absorbOnlyBackgrounds.containsKey(id) ? id : null,
        absorbLook: false,
      ),
    );
  }

  /// Wears a whole look: [prefs] go to the account, the rest stays here.
  static void _wearLook(
    BoThemePrefs prefs, {
    bool fromCover = false,
    String? absorbBackground,
    String? type,
    Color? tint,
  }) => _wear(
    notifier.value.copyWith(
      prefs: prefs,
      fromCover: fromCover,
      absorbBackground: () => absorbBackground,
      absorbLook: false,
      type: () => type,
      tint: () => tint,
    ),
  );

  /// Wears template [t], dropping the Absorb-only parts it doesn't have.
  static void applyTemplate(BoThemeTemplate t) => _wearLook(t.applyTo(prefs));

  /// Wears Style [st]: its BookOrbit parts go to the account, its type, tint
  /// and any Absorb-only background stay here.
  static void applyStyle(ForkStyle st) =>
      _wearLook(st.template.applyTo(prefs), absorbBackground: st.absorbBackground, type: st.type, tint: st.tint);

  /// Picks the heading type [id] (forkTypes), or null for the style's own.
  static void setType(String? id) => _wear(notifier.value.copyWith(type: () => id, absorbLook: false));

  /// Wears saved theme [t]; its BookOrbit parts go to the account.
  static void applySaved(ForkSavedTheme t) => _wearLook(
    t.prefs.copyWith(theme: prefs.theme),
    fromCover: t.fromCover,
    absorbBackground: t.absorbBackground,
    type: t.type,
    tint: t.tint,
  );

  /// Wears the Absorb theme: upstream's own look, BookOrbit's set aside.
  static void useAbsorbLook() => _wear(notifier.value.copyWith(absorbLook: true));

  static Future<List<ForkSavedTheme>> _readSaved() async {
    final raw = await ScopedPrefs.getString(_savedKey);
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is List) return List.unmodifiable(list.map(ForkSavedTheme.fromJson).nonNulls);
    } catch (_) {}
    return const [];
  }

  static void _writeSaved(List<ForkSavedTheme> list) {
    saved.value = List.unmodifiable(list);
    _save(_savedKey, jsonEncode([for (final t in list) t.toJson()]));
  }

  /// Saves the theme being worn as [name], on this device only.
  static void saveCurrent(String name) => _writeSaved([...saved.value, ForkSavedTheme.of(name.trim(), notifier.value)]);

  static void renameSaved(ForkSavedTheme t, String name) =>
      _writeSaved([for (final s in saved.value) identical(s, t) ? s.renamed(name.trim()) : s]);

  /// Puts [t] back at [index] (a delete's Undo).
  static void restoreSaved(ForkSavedTheme t, int index) =>
      _writeSaved([...saved.value]..insert(index.clamp(0, saved.value.length), t));

  static void deleteSaved(ForkSavedTheme t) => _writeSaved([...saved.value]..removeWhere((s) => identical(s, t)));

  static void setFollowBookOrbit(bool value) {
    if (value == notifier.value.followBookOrbit) return;
    notifier.value = notifier.value.copyWith(followBookOrbit: value);
    _save(_followKey, value);
    if (value) unawaited(ForkThemeSync.pull(fresh: true));
  }

  /// main.dart's applyThemeMode tells the theme the mode Absorb wears, which
  /// is Absorb's own setting; this only keeps the copy here in step. Startup
  /// and account switches call it before load, so it neither saves nor sends.
  static void noteMode(String absorbMode) {
    final id = _modeId(absorbMode);
    if (id == prefs.theme) return;
    notifier.value = notifier.value.copyWith(prefs: prefs.copyWith(theme: id));
  }

  /// The user picked [absorbMode] in Absorb's own mode picker, which has
  /// already applied it (and noteMode copied it here): save and send it.
  static void userPickedMode(String absorbMode) {
    // The frame hasn't drawn the new mode yet.
    beforeChange?.call();
    noteMode(absorbMode);
    _markUnsentKeys({'theme'});
    _save(_prefsKey, jsonEncode(prefs.toJson()));
    ForkThemeSync.schedulePush();
  }

  static void _markUnsent(BoThemePrefs before, BoThemePrefs after) {
    final a = before.toJson(), b = after.toJson();
    _markUnsentKeys({
      for (final k in b.keys)
        if (a[k] != b[k]) k,
    });
  }

  static void _markUnsentKeys(Set<String> changed) {
    // Unfollowed, the theme is this device's own and nothing is owed.
    if (!notifier.value.followBookOrbit) return;
    if (changed.difference(_unsent).isEmpty) return;
    _unsent = {..._unsent, ...changed};
    _save(_unsentKey, _unsent.toList());
  }

  /// Marks [keys] as saved, unless they changed again since [sent] was taken.
  static void _markSent(Iterable<String> keys, Map<String, Object?> sent) {
    final now = prefs.toJson();
    final left = {..._unsent}..removeAll(keys.where((k) => now[k] == sent[k]));
    if (left.length == _unsent.length) return;
    _unsent = left;
    _save(_unsentKey, left.isEmpty ? null : left.toList());
  }

  /// Applies a theme the server sent, without revealing it or sending it back.
  static void _adopt(BoThemePrefs next) {
    final s = notifier.value;
    // A new background from BookOrbit replaces the Absorb-only one.
    final own = s.absorbBackground;
    final keepOwn = own == null || absorbOnlyBackgrounds[own] == next.background;
    // So does a different accent the exact tint stood in for.
    final keepTint = next.accent == s.prefs.accent;
    _wear(
      s.copyWith(prefs: next, absorbBackground: keepOwn ? null : () => null, tint: keepTint ? null : () => null),
      fromServer: true,
    );
  }

  static void _applyMode(String id) {
    if (id == _modeId(shownMode)) return;
    applyThemeMode(id);
    unawaited(PlayerSettings.setThemeMode(id));
  }

  /// Puts the theme back as a new install has it, for tests.
  @visibleForTesting
  static void resetForTest() {
    ForkThemeSync._cancelQueued();
    ForkThemeSync._api = null;
    ForkThemeSync._account = null;
    ForkThemeSync._busy = false;
    ForkThemeSync._lastFresh = null;
    _unsent = {};
    _chosen = false;
    _saving = Future.value();
    _palettes.clear();
    _upstream = null;
    beforeChange = null;
    ForkCorners.style.value = forkCornerStyleDefault;
    saved.value = const [];
    status.value = ForkThemeSyncStatus.offServer;
    notifier.value = initial;
  }

  /// The light and dark schemes main.dart builds its themes on.
  /// [light] and [dark] are upstream's, worn as they are under the Absorb theme.
  static ({ColorScheme light, ColorScheme dark}) schemes({
    required ColorScheme light,
    required ColorScheme dark,
    Color? coverPrimary,
    required bool flat,
  }) {
    _upstream = (light: light, dark: dark);
    final s = notifier.value;
    if (s.absorbLook) return _upstream!;
    final cover = s.fromCover ? coverPrimary : s.tint;
    final lp = BoPalette.resolve(s.prefs, Brightness.light, coverAccent: cover, flat: flat);
    final dp = BoPalette.resolve(s.prefs, Brightness.dark, coverAccent: cover, flat: flat);
    _palettes[Brightness.light] = lp;
    _palettes[Brightness.dark] = dp;
    return (light: lp.toScheme(), dark: dp.toScheme());
  }

  /// Dresses a ThemeData main.dart built in the theme's corners and type.
  /// The Absorb look keeps upstream's theme but for its corners (corners.dart).
  static ThemeData dress(ThemeData t, {bool isEink = false}) {
    if (absorbLook) return ForkCorners.dressAbsorb(t);
    final cs = t.colorScheme;
    final type = notifier.value.wornType;
    final cardSide = isEink ? const BorderSide(color: Colors.black38) : BorderSide(color: cs.outlineVariant);
    final dressed = t.copyWith(
      scaffoldBackgroundColor: cs.surface,
      textTheme: type != null ? _styleType(t.textTheme, type) : t.textTheme,
      primaryTextTheme: type != null ? _styleType(t.primaryTextTheme, type) : t.primaryTextTheme,
      cardTheme: t.cardTheme.copyWith(color: cs.surfaceContainerHigh),
      navigationBarTheme: t.navigationBarTheme.copyWith(
        backgroundColor: cs.surface,
        indicatorColor: isEink
            ? Colors.black
            : cs.primary.withValues(alpha: cs.brightness == Brightness.dark ? 0.2 : 0.16),
      ),
      appBarTheme: t.appBarTheme.copyWith(backgroundColor: cs.surface),
      bottomSheetTheme: t.bottomSheetTheme.copyWith(backgroundColor: cs.surfaceContainerLow),
      dialogTheme: t.dialogTheme.copyWith(backgroundColor: cs.surfaceContainer),
    );
    final r = ForkCorners.base;
    final card = dressed.cardTheme.shape;
    final shaped = switch (r) {
      final radius? => ForkCorners.shape(dressed, radius, cardSide: cardSide),
      null when card is RoundedRectangleBorder =>
        dressed.copyWith(cardTheme: dressed.cardTheme.copyWith(shape: card.copyWith(side: cardSide))),
      _ => dressed,
    };
    return isEink || flatNotifier.value ? shaped : forkSurfaceControls(shaped, r);
  }

  /// What main.dart rebuilds the theme on: the theme and the corner choice.
  static final Listenable looks = Listenable.merge([notifier, ForkCorners.style]);

  /// A style's type: Inter for text, [type]'s face for titles and headings.
  static TextTheme _styleType(TextTheme base, ForkType type) {
    final t = base.apply(fontFamily: forkInterFont);
    TextStyle? heading(TextStyle? s) =>
        s?.copyWith(fontFamily: type.heading, fontWeight: type.weight, fontStyle: type.style);
    return t.copyWith(
      displayLarge: heading(t.displayLarge),
      displayMedium: heading(t.displayMedium),
      displaySmall: heading(t.displaySmall),
      headlineLarge: heading(t.headlineLarge),
      headlineMedium: heading(t.headlineMedium),
      headlineSmall: heading(t.headlineSmall),
    );
  }

  /// The heading face of the active style, for screens that set it by hand.
  static String? get headingFont => notifier.value.wornType?.heading;

  /// The book sheet's serif heading face when the style sets none.
  static const serifFont = forkSourceSerifFont;
}

/// Keeps the theme and the account's BookOrbit theme in step: the account's
/// theme is read on sign-in and whenever the app comes back, and changes made
/// here are written back after a short pause.
class ForkThemeSync {
  ForkThemeSync._();

  static BookOrbitApiService? _api;

  /// The account [_api] belongs to (its ScopedPrefs scope). The auth provider
  /// builds a new service object on every change, so identity says nothing.
  static String? _account;
  static Timer? _pushTimer;
  static bool _busy = false;
  static DateTime? _lastFresh;

  static bool get _following => ForkTheme.notifier.value.followBookOrbit;

  /// Whether [account] is still the signed-in account [_api] talks to.
  static bool _current(String? account) =>
      account != null && account == _account && UserAccountService().activeScopeKey == account;

  /// Library's updateAuth hands over the signed-in service (null signed out).
  static void attach(ApiService? api) {
    final bo = api is BookOrbitApiService ? api : null;
    final account = bo == null ? null : UserAccountService().activeScopeKey;
    if (account != null && account == _account) {
      // The same account with a new service (a fresh token or server URL).
      _api = bo;
      return;
    }
    _api = bo;
    _account = account;
    _cancelQueued();
    ForkTheme.status.value = bo == null ? ForkThemeSyncStatus.offServer : ForkThemeSyncStatus.working;
    if (bo != null) unawaited(pull(fresh: true));
  }

  static void _cancelQueued() {
    _pushTimer?.cancel();
    _pushTimer = null;
  }

  /// Reads the account's theme and wears it. Changes made here and not yet
  /// sent are sent instead, on top of what the server holds.
  static Future<void> pull({bool fresh = false}) async {
    if (_api == null || !_following || _busy || _pushTimer != null) return;
    if (ForkTheme._unsent.isNotEmpty) return _send();
    // Resuming the app asks for BookOrbit's sync setting at most once a minute.
    final now = DateTime.now();
    final last = _lastFresh;
    fresh = fresh || last == null || now.difference(last) > const Duration(minutes: 1);
    final api = _api!, account = _account;
    _busy = true;
    ForkTheme.status.value = ForkThemeSyncStatus.working;
    try {
      final res = await api.forkReadTheme(fresh: fresh);
      if (fresh) _lastFresh = now;
      if (!_current(account)) return;
      if (res == null) {
        ForkTheme.status.value = ForkThemeSyncStatus.failed;
        return;
      }
      if (!res.accountSync) {
        ForkTheme.status.value = ForkThemeSyncStatus.accountDeviceOnly;
        return;
      }
      // A change made while reading goes out next, merged. If its own send
      // already gave way to this read, nothing else will send it.
      if (_pushTimer != null || ForkTheme._unsent.isNotEmpty) {
        if (_pushTimer == null) schedulePush();
        return;
      }
      final settings = res.settings;
      if (settings == null && ForkTheme.absorbLook) {
        // Nothing to give an empty account until a BookOrbit theme is picked.
        ForkTheme.status.value = ForkThemeSyncStatus.synced;
        return;
      } else if (settings == null) {
        // The account syncs but has saved nothing yet: this theme seeds it.
        ForkTheme._unsent = {...ForkTheme.prefs.toJson().keys};
      } else {
        ForkTheme._adopt(BoThemePrefs.fromJson(settings, base: ForkTheme.prefs));
        ForkTheme.status.value = ForkThemeSyncStatus.synced;
        return;
      }
    } finally {
      _busy = false;
      // Another account signed in while this read was out, and its own read
      // gave way to this one: read it now.
      if (_api != null && _account != account) unawaited(pull(fresh: true));
    }
    await _send();
  }

  /// Sends now whatever is waiting, or reads the account's theme if nothing is
  /// (the Themes sheet's Check again).
  static Future<void> syncNow() async {
    _cancelQueued();
    _lastFresh = null;
    await pull(fresh: true);
  }

  /// How long the theme must be quiet before it is sent, as in BookOrbit's
  /// own client.
  @visibleForTesting
  static Duration sendDelay = const Duration(milliseconds: 1500);

  /// Sends the theme after [sendDelay] of quiet.
  static void schedulePush() {
    if (_api == null || !_following) return;
    _cancelQueued();
    _pushTimer = Timer(sendDelay, () {
      _pushTimer = null;
      unawaited(_send());
    });
  }

  /// Writes the changed keys over the account's current theme, so a change
  /// made in BookOrbit since the last read isn't undone. BookOrbit's sync
  /// setting is read first every time; with it off nothing is written.
  static Future<void> _send() async {
    final api = _api, account = _account;
    if (api == null || !_following || _busy || !_current(account)) return;
    final keys = {...ForkTheme._unsent};
    if (keys.isEmpty) return;
    _busy = true;
    ForkTheme.status.value = ForkThemeSyncStatus.working;
    try {
      final res = await api.forkReadTheme(fresh: true);
      _lastFresh = DateTime.now();
      if (!_current(account)) return;
      if (res == null) {
        ForkTheme.status.value = ForkThemeSyncStatus.failed;
        return;
      }
      if (!res.accountSync) {
        // "This device only" in BookOrbit: its theme stays its own.
        ForkTheme._markSent(keys, ForkTheme.prefs.toJson());
        ForkTheme.status.value = ForkThemeSyncStatus.accountDeviceOnly;
        return;
      }
      final local = ForkTheme.prefs.toJson();
      final merged = BoThemePrefs.fromJson({
        ...?res.settings,
        for (final k in keys) k: local[k],
      }, base: ForkTheme.prefs);
      final sent = boThemePutSettings(res.settings, merged);
      final ok = await api.forkWriteTheme(sent);
      if (!_current(account)) return;
      if (!ok) {
        ForkTheme.status.value = ForkThemeSyncStatus.failed;
        return;
      }
      ForkTheme._markSent(keys, sent);
      // Wear what BookOrbit changed meanwhile, keeping what changed here since.
      if (ForkTheme._unsent.isEmpty) ForkTheme._adopt(merged);
      ForkTheme.status.value = ForkThemeSyncStatus.synced;
    } finally {
      _busy = false;
    }
    // Changes made during the send go out after it.
    if (ForkTheme._unsent.isNotEmpty && _pushTimer == null && _current(account)) schedulePush();
  }
}
