import 'dart:async';
import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../main.dart' show rootNavigatorKey;
import '../../widgets/fork/settings_restore_prompt.dart';
import '../../widgets/overlay_toast.dart';
import '../api_service.dart';
import '../scoped_prefs.dart';
import '../settings_sync_service.dart';
import '../user_account_service.dart';
import 'account_backend.dart';
import 'settings_sync_copies.dart';
import 'theme/theme_store.dart';

export '../../widgets/fork/settings_copies_sheet.dart'
    show ForkSettingsCopiesTile;
export 'fork_backup.dart' show forkBackupKey, forkTrimSynced;
// ReadMeABook is hidden, so its sync switch and its token stay off.
export 'rmab_hidden.dart' show forkShowRmab;

// Fork-owned: settings sync through the signed-in BookOrbit account instead
// of a WebDAV folder. SettingsSyncService keeps all of its own logic (what
// travels, merging, change checks); hooks in it swap only the transport, so
// an Audiobookshelf account still syncs through WebDAV exactly as upstream.
// See FORK_NOTES.md.

const kForkBoSyncTitle = 'Sync settings between devices via BookOrbit';
const kForkBoSyncSubtitle =
    'Keep your settings in step through your BookOrbit account';
const kForkBoSyncDisabled =
    'Settings sync is turned off on your BookOrbit server. An admin can turn it on in BookOrbit under Settings, Fork settings.';
const kForkBoSyncSignedOut = 'Sign in to BookOrbit again to sync';
const kForkBoSyncTooLarge =
    'Your settings are too large for the BookOrbit server to store';
const kForkBoSyncNotReady = 'Not connected to BookOrbit yet';
const kForkBoSyncOffTitle = 'Sync is off on your server';
const kForkBoCopyUnavailable = 'This settings copy is no longer available';
const kForkBoCopyUploadFailed =
    'Settings restored on this device. Upload to BookOrbit failed.';
const kForkBoSettingsRestored = 'Lectern settings restored';
const kForkBoRestoreFailed =
    'Could not restore your settings. Lectern will ask again next time it starts.';
const kForkBoSyncTurnOnFailed =
    'Could not reach BookOrbit, so sync stays off. Try again shortly.';
const kForkBoSyncBusy = 'Settings sync is already running. Try again shortly.';

/// Bumped after a synced download is applied, so screens holding settings in
/// state re-read them. Upstream's Settings screen only re-read its queue mode,
/// and showed the old values until the app restarted.
final forkSettingsImported = ValueNotifier<int>(0);

/// Settings that BookOrbit syncs on its own and so never ride in the settings
/// payload on a BookOrbit account: the light or dark mode travels with the
/// BookOrbit theme (ForkThemeSync), while the app follows that theme.
const kForkBoThemeOwnedSettings = {'themeMode'};

/// Settings that belong to the phone on BookOrbit: how often it checks for
/// notifications goes with its own permission and battery rules, and an
/// older copy's 0, the old default, would turn the check off unasked.
const kForkBoPhoneSettings = {'episodeNotifIntervalMinutes'};

/// The code BookOrbit sends when an admin has settings sync switched off.
const kForkBoSyncDisabledCode = 'ABSORB_SETTINGS_SYNC_DISABLED';

/// Thrown instead of handing back the 403, so the sync service files it as
/// a network failure and backs off rather than asking again every 45 seconds.
class ForkBoSyncDisabledException implements Exception {
  @override
  String toString() => kForkBoSyncDisabled;
}

class ForkBoSettingsSync {
  ForkBoSettingsSync._();

  static BookOrbitApiService? _api;
  static String? _account;
  static const _sourceKey = 'fork_bookorbit_settings_sync_source';
  static String? _lastDevice;
  static Future<void>? _sourceLoad;
  static ForkSettingsDevice? _device;
  static Future<void>? _deviceLoad;
  static final _sourceChanged = ValueNotifier<int>(0);
  static ValueListenable<int> get sourceChanged => _sourceChanged;

  static final _restoreRequestKey = Object();
  static bool _restoring = false;
  static ({String account, int? id})? get _restoreRequest =>
      Zone.current[_restoreRequestKey] as ({String account, int? id})?;

  /// Completes on the first [attach]. At launch the sync service pulls before
  /// sign-in has handed over the API, so the address waits for it once.
  static final Completer<void> _attached = Completer<void>();
  static const _attachWait = Duration(seconds: 20);

  /// The last status BookOrbit answered with, for [describe].
  static int? _lastStatus;
  static bool _serverDisabled = false;

  /// Library's updateAuth hands over the signed-in service (null signed out).
  static void attach(ApiService? api) {
    final bo = api is BookOrbitApiService ? api : null;
    final account = bo == null ? null : UserAccountService().activeScopeKey;
    final accountChanged = account != _account;
    _api = bo;
    _account = account;
    if (!_attached.isCompleted) _attached.complete();
    if (accountChanged) {
      _lastStatus = null;
      _serverDisabled = false;
      _lastDevice = null;
      _sourceLoad = account == null ? null : _loadSource(account);
    }
    if (bo != null) _deviceLoad ??= _readDevice();
    if (accountChanged && account != null) {
      unawaited(firstSync = _firstSync(account));
    }
  }

  static const _enabledKey = 'settingsSyncEnabled';

  /// Set for an account that had nothing saved on this device when it signed
  /// in, until its first sync is settled. Kept across launches, so a server
  /// that was down or a closed app only puts the question off.
  static const _newHereKey = 'fork_settings_sync_new_here';
  static final _firstSyncKey = Object();

  @visibleForTesting
  static Future<void>? firstSync;

  /// Asks a new sign-in whether to take the stored copy.
  @visibleForTesting
  static Future<bool?> Function({
    String? device,
    DateTime? savedAt,
    required Future<bool> Function() wanted,
  })
  askRestore = forkAskRestoreSettings;

  /// True while a restore or backup question waits to show or is on screen,
  /// so the sign-in logging question waits its turn.
  static bool asking = false;

  /// Asks a new sign-in with nothing stored whether to start backing up.
  @visibleForTesting
  static Future<bool?> Function({required Future<bool> Function() wanted})
  askBackUp = forkAskBackUpSettings;

  /// Asks whose settings win when sync is switched on: true for the stored
  /// copy, false for this device's, null to leave sync off.
  @visibleForTesting
  static Future<bool?> Function({String? device, DateTime? savedAt}) askTurnOn =
      forkAskTurnOnSync;

  static bool _turningOn = false;

  /// Runs before the sync page switches sync on; false leaves it off. A device
  /// with no record of a sync sends before it fetches, so it would replace the
  /// stored copy with its own settings. Here the user picks, and that first
  /// sync is done before the switch goes on.
  static Future<bool> turnOn() async {
    if (!active) return true;
    if (_turningOn) return false;
    _turningOn = true;
    try {
      final base = await ScopedPrefs.getString('settingsSyncBase');
      if (base != null && base.isNotEmpty) return true;
      final (api, account) = await _require();
      final stored = _note(await api.forkSettingsSyncGet(), account);
      final sync = SettingsSyncService();
      var useStored = false;
      if (stored.statusCode == 200) {
        final body = utf8.decode(stored.bodyBytes);
        final answer = await askTurnOn(
          device: ForkSettingsDevice.nameFromPayload(body),
          savedAt: forkSettingsSavedAt(body),
        );
        if (answer == null) return false;
        _checkAccount(account);
        useStored = answer;
      } else if (stored.statusCode != 404) {
        throw StateError('Settings copy HTTP ${stored.statusCode}');
      }
      if (!await _runFirst(
        useStored ? () => sync.pull(force: true) : sync.push,
      )) {
        throw StateError('First sync failed');
      }
      _checkAccount(account);
      await ScopedPrefs.remove(_newHereKey);
      return true;
    } catch (e) {
      debugPrint('[SettingsSync] not turned on: ${e.runtimeType}');
      showNavigatorOverlayToast(
        rootNavigatorKey.currentState,
        _serverDisabled ? kForkBoSyncDisabled : kForkBoSyncTurnOnFailed,
        icon: Icons.error_outline_rounded,
      );
      return false;
    } finally {
      _turningOn = false;
    }
  }

  /// Runs [sync] while the switch is still off. True when it went through.
  static Future<bool> _runFirst(Future<SyncResult> Function() sync) async {
    final r = await runZoned(sync, zoneValues: {_firstSyncKey: true});
    if (!r.ok || r.message == 'busy') return false;
    // The copy may have brought the choice to follow the BookOrbit theme.
    unawaited(ForkThemeSync.pull(fresh: true));
    return true;
  }

  /// Whether the caller is the first sync itself, which runs before sync
  /// counts as on.
  static bool get inFirstSync => Zone.current[_firstSyncKey] == true;

  /// Called on every sign-in, before anything is saved for the account.
  static Future<void> noteSignIn() async {
    final scope = UserAccountService().activeScopeKey;
    if (scope.isEmpty || !active) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getKeys().any((k) => k.startsWith('$scope:'))) return;
      await prefs.setBool(ScopedPrefs.keyForScope(scope, _newHereKey), true);
    } catch (_) {
      // Sync then stays off if a copy is stored, as on a device in use.
    }
  }

  /// Sync is on by default on BookOrbit, but only once a first sync has
  /// worked. The sync service sends before it fetches on a device that never
  /// synced, so simply defaulting the switch to on would let a new phone
  /// replace the stored copy with factory settings. With nothing stored, a
  /// device new to the account asks whether to back up (not now leaves sync
  /// off); one already in use sends its own. With a copy stored, a device new to the account
  /// asks whether to restore it; one already in use stays off, as either way
  /// round would overwrite something. Starting fresh leaves sync off too: on,
  /// it would reset the account's other devices. A switch the user has
  /// touched is left alone.
  static Future<void> _firstSync(String account) async {
    Future<bool> undecided() async =>
        _account == account &&
        UserAccountService().activeScopeKey == account &&
        await ScopedPrefs.getBool(_enabledKey) == null;
    final sync = SettingsSyncService();
    try {
      if (!await undecided()) return;
      final (api, _) = await _require();
      final stored = _note(await api.forkSettingsSyncGet(), account);
      if (!await undecided()) return;
      if (stored.statusCode == 404) {
        if (await ScopedPrefs.getBool(_newHereKey) == true) {
          asking = true;
          final bool? backUp;
          try {
            backUp = await askBackUp(wanted: undecided);
          } finally {
            asking = false;
          }
          if (backUp == null || !await undecided()) return;
          if (!backUp) {
            await sync.setEnabled(false);
            await ScopedPrefs.remove(_newHereKey);
            return;
          }
        }
        if (!await _runFirst(sync.push)) return;
      } else {
        if (stored.statusCode != 200) return;
        if (await ScopedPrefs.getBool(_newHereKey) != true) return;
        final body = utf8.decode(stored.bodyBytes);
        asking = true;
        final bool? restore;
        try {
          restore = await askRestore(
            device: ForkSettingsDevice.nameFromPayload(body),
            savedAt: forkSettingsSavedAt(body),
            wanted: undecided,
          );
        } finally {
          asking = false;
        }
        if (restore == null || !await undecided()) return;
        if (!restore) {
          await sync.setEnabled(false);
          await ScopedPrefs.remove(_newHereKey);
          return;
        }
        final restored = await _runFirst(() => sync.pull(force: true));
        showNavigatorOverlayToast(
          rootNavigatorKey.currentState,
          restored ? kForkBoSettingsRestored : kForkBoRestoreFailed,
          icon: restored
              ? Icons.check_circle_outline_rounded
              : Icons.error_outline_rounded,
        );
        if (!restored) return;
      }
      if (!await undecided()) return;
      await sync.setEnabled(true);
      await ScopedPrefs.remove(_newHereKey);
      debugPrint('[SettingsSync] on by default for this BookOrbit account');
    } catch (e) {
      debugPrint('[SettingsSync] first sync skipped: ${e.runtimeType}');
    }
  }

  static Future<void> _loadSource(String account) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(
        ScopedPrefs.keyForScope(account, _sourceKey),
      );
      if (_account == account) _lastDevice = name;
    } catch (_) {
      // A missing source label does not affect sync.
    }
  }

  static Future<void> _readDevice() async {
    final platform = ForkSettingsPlatform.parse(defaultTargetPlatform.name);
    if (platform == null) return;
    try {
      final plugin = DeviceInfoPlugin();
      Future<ForkSettingsDevice> read() async {
        switch (platform) {
          case ForkSettingsPlatform.android:
            final info = await plugin.androidInfo;
            return ForkSettingsDevice.named(
              platform,
              name: info.model,
              manufacturer: info.manufacturer,
            );
          case ForkSettingsPlatform.ios:
            return ForkSettingsDevice.named(
              platform,
              name: (await plugin.iosInfo).name,
            );
          case ForkSettingsPlatform.windows:
            return ForkSettingsDevice.named(
              platform,
              name: (await plugin.windowsInfo).computerName,
            );
          case ForkSettingsPlatform.macos:
            return ForkSettingsDevice.named(
              platform,
              name: (await plugin.macOsInfo).computerName,
            );
          case ForkSettingsPlatform.linux:
            return ForkSettingsDevice.named(
              platform,
              name: (await plugin.linuxInfo).prettyName,
            );
        }
      }

      _device = await read().timeout(const Duration(seconds: 2));
    } catch (_) {
      _device = ForkSettingsDevice.named(platform);
    }
  }

  /// Whether the signed-in account is on BookOrbit. Read from the saved
  /// account, so it is right at launch before [attach] has run.
  static bool get active {
    // Keep a restore on the BookOrbit transport if the account changes.
    // _current rejects the old scope instead of falling through to WebDAV.
    if (_restoreRequest != null) return true;
    return forkOnBookOrbit();
  }

  static Future<BookOrbitApiService?> _current() async {
    if (!_attached.isCompleted) {
      await _attached.future.timeout(_attachWait, onTimeout: () {});
    }
    final api = _api;
    final restore = _restoreRequest;
    if (api == null ||
        _account != UserAccountService().activeScopeKey ||
        (restore != null && _account != restore.account)) {
      return null;
    }
    return api;
  }

  /// Stands in for the WebDAV folder address. Null until signed in, which
  /// the sync service reads as "not set up yet".
  static Future<String?> url() async {
    final api = await _current();
    await _sourceLoad;
    await _deviceLoad;
    return api == null || !identical(api, _api)
        ? null
        : '${api.baseUrl}/api/v1/absorb-settings-sync';
  }

  static Future<http.Response> get() async {
    final (api, account) = await _require();
    final id = _restoreRequest?.id;
    final response = _note(
      id == null
          ? await api.forkSettingsSyncGet()
          : await api.forkSettingsSyncVersion(id),
      account,
    );
    if (response.statusCode == 200) {
      await _saveSource(
        account,
        ForkSettingsDevice.nameFromPayload(utf8.decode(response.bodyBytes)),
      );
      final prefs = await SharedPreferences.getInstance();
      final (:body, :held) = forkHoldUnsentHighlights(
        utf8.decode(response.bodyBytes),
        (itemId) => prefs.getString(
          ScopedPrefs.keyForScope(account, 'ebook_annotations_$itemId'),
        ),
      );
      _checkAccount(account);
      final key = ScopedPrefs.keyForScope(account, _heldKey);
      if (held.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, jsonEncode(held));
      }
      return http.Response.bytes(utf8.encode(body), 200);
    }
    return response;
  }

  /// Highlights in the stored copy that another device has yet to send to
  /// BookOrbit. Not shown or sent from here, only passed on in uploads.
  static const _heldKey = 'fork_settings_sync_held_highlights';

  static Future<http.Response> put(String body) async {
    final (api, account) = await _require();
    await _deviceLoad;
    _checkAccount(account);
    final device = _device;
    final prefs = await SharedPreferences.getInstance();
    final held = prefs.getString(ScopedPrefs.keyForScope(account, _heldKey));
    if (device != null || held != null) {
      final payload = jsonDecode(body) as Map<String, dynamic>;
      if (device != null) payload['device'] = device.toJson();
      if (held != null) forkWithHeldHighlights(payload, jsonDecode(held));
      body = jsonEncode(payload);
    }
    _checkAccount(account);
    final response = _note(await api.forkSettingsSyncPut(body), account);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      await _saveSource(account, device?.name);
    }
    return response;
  }

  static Future<void> _saveSource(String account, String? name) async {
    await _sourceLoad;
    _checkAccount(account);
    if (_lastDevice == name) return;
    _lastDevice = name;
    _sourceChanged.value++;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = ScopedPrefs.keyForScope(account, _sourceKey);
      if (name == null) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, name);
      }
    } catch (_) {
      // The transport succeeded even if the label could not be persisted.
    }
  }

  /// The copies of [scope]'s account. Their ids mean nothing on another one,
  /// so a sheet left open across a switch must not list that account's.
  static Future<List<ForkSettingsVersion>> versions(String scope) async {
    final (api, account) = await _require();
    if (account != scope) throw StateError(kForkBoSyncNotReady);
    final response = _note(
      await api.forkSettingsSyncVersions().timeout(const Duration(seconds: 8)),
      account,
    );
    if (response.statusCode != 200) {
      throw StateError('Settings copies HTTP ${response.statusCode}');
    }
    return ForkSettingsVersion.parseList(utf8.decode(response.bodyBytes));
  }

  /// Deletes an older copy of [scope]'s account, as [versions] listed it.
  static Future<void> deleteVersion(String scope, int id) async {
    final (api, account) = await _require();
    if (account != scope) throw StateError(kForkBoSyncNotReady);
    final response = _note(
      await api.forkSettingsSyncDeleteVersion(id),
      account,
    );
    if (response.statusCode != 204) {
      throw StateError('Delete settings copy HTTP ${response.statusCode}');
    }
  }

  static Future<ForkSettingsRestoreResult> restoreVersion(int id) async {
    if (_restoring) {
      return const ForkSettingsRestoreResult(
        ForkSettingsRestoreOutcome.failed,
        problem: kForkBoSyncBusy,
      );
    }
    _restoring = true;
    try {
      final (_, account) = await _require();
      final sync = SettingsSyncService();
      // Pin only this pull. A timer or a manual sync in another zone must
      // still fetch the latest copy, even while this request is outstanding.
      final pulled = await runZoned(
        () => sync.pull(force: true),
        zoneValues: {_restoreRequestKey: (account: account, id: id)},
      );
      // A copy identical to the settings here: pull's own no-change answer,
      // which force does not skip.
      if (pulled.ok && pulled.message == 'up to date') {
        return const ForkSettingsRestoreResult(
          ForkSettingsRestoreOutcome.unchanged,
        );
      }
      if (!pulled.ok || pulled.message != 'applied') {
        final problem = switch (pulled.status) {
          SyncStatus.noRemote => kForkBoCopyUnavailable,
          SyncStatus.ok => kForkBoSyncBusy,
          _ => describe(pulled),
        };
        return ForkSettingsRestoreResult(
          ForkSettingsRestoreOutcome.failed,
          problem: problem,
        );
      }
      try {
        if (_account == account &&
            UserAccountService().activeScopeKey == account) {
          final pushed = await runZoned(
            sync.push,
            zoneValues: {_restoreRequestKey: (account: account, id: null)},
          );
          if (pushed.ok && pushed.message != 'busy') {
            return const ForkSettingsRestoreResult(
              ForkSettingsRestoreOutcome.applied,
            );
          }
        }
      } catch (_) {
        // The copy was already applied locally.
      }
      return const ForkSettingsRestoreResult(
        ForkSettingsRestoreOutcome.failed,
        problem: kForkBoCopyUploadFailed,
      );
    } catch (_) {
      return const ForkSettingsRestoreResult(ForkSettingsRestoreOutcome.failed);
    } finally {
      _restoring = false;
    }
  }

  static Future<(BookOrbitApiService, String)> _require() async {
    final api = await _current();
    final account = _account;
    final restore = _restoreRequest;
    if (api == null ||
        !identical(api, _api) ||
        account == null ||
        UserAccountService().activeScopeKey != account ||
        (restore != null && restore.account != account)) {
      throw StateError(kForkBoSyncNotReady);
    }
    return (api, account);
  }

  static void _checkAccount(String account) {
    if (_account != account || UserAccountService().activeScopeKey != account) {
      throw StateError(kForkBoSyncNotReady);
    }
  }

  static http.Response _note(http.Response r, String account) {
    _checkAccount(account);
    _lastStatus = r.statusCode;
    _serverDisabled = isDisabledResponse(r.statusCode, r.body);
    if (_serverDisabled) throw ForkBoSyncDisabledException();
    return r;
  }

  /// Whether BookOrbit refused because the admin switch is off.
  static bool isDisabledResponse(int status, String body) {
    if (status != 403) return false;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return decoded['code'] == kForkBoSyncDisabledCode ||
            decoded['errorCode'] == kForkBoSyncDisabledCode;
      }
    } catch (_) {}
    return false;
  }

  /// Whether settings entry [key] stays off the payload, both ways.
  static bool staysLocal(String key) => staysLocalFor(
    key,
    active: active,
    followsTheme: ForkTheme.notifier.value.followBookOrbit,
  );

  /// The theme's settings stay only while the BookOrbit theme carries them
  /// ([followsTheme]); the phone's always do.
  static bool staysLocalFor(
    String key, {
    required bool active,
    bool followsTheme = true,
  }) =>
      active &&
      (kForkBoPhoneSettings.contains(key) ||
          (followsTheme && kForkBoThemeOwnedSettings.contains(key)));

  /// The status banner's heading when the last problem was the admin switch;
  /// upstream's says the server could not be reached, which it was.
  static String? problemTitle() =>
      active && _serverDisabled ? kForkBoSyncOffTitle : null;

  /// The sync page's wording for [r] when BookOrbit carries the sync, or
  /// null to keep upstream's. Upstream's speaks of WebDAV addresses and
  /// passwords, which a BookOrbit user never typed.
  static String? describe(SyncResult r) {
    if (!active) return null;
    return describeFor(
      r.status,
      lastStatus: _lastStatus,
      serverDisabled: _serverDisabled,
    );
  }

  static String? describeFor(
    SyncStatus status, {
    int? lastStatus,
    bool serverDisabled = false,
  }) {
    if (status == SyncStatus.ok || status == SyncStatus.noRemote) return null;
    if (serverDisabled) return kForkBoSyncDisabled;
    if (status == SyncStatus.notConfigured) return kForkBoSyncNotReady;
    if (status == SyncStatus.authFailed) return kForkBoSyncSignedOut;
    if (lastStatus == 413) return kForkBoSyncTooLarge;
    return null;
  }

  /// The line under "Last synced": which device uploaded the copy.
  static String summary() {
    final base = _api?.baseUrl;
    final host = base == null ? null : Uri.tryParse(base)?.host;
    return forkSettingsSyncSummary(
      host: host,
      lastDevice: _lastDevice,
      thisDevice: _device?.name,
    );
  }
}
