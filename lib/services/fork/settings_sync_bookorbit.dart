import 'dart:async';
import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../api_service.dart';
import '../scoped_prefs.dart';
import '../settings_sync_service.dart';
import '../user_account_service.dart';
import 'settings_sync_copies.dart';

export '../../widgets/fork/settings_copies_sheet.dart'
    show ForkSettingsCopiesTile;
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
const kForkBoSyncBusy = 'Settings sync is already running. Try again shortly.';

/// Bumped after a synced download is applied, so screens holding settings in
/// state re-read them. Upstream's Settings screen only re-read its queue mode,
/// and showed the old values until the app restarted.
final forkSettingsImported = ValueNotifier<int>(0);

/// Settings that BookOrbit syncs on its own and so never ride in the settings
/// payload on a BookOrbit account: the light or dark mode travels with the
/// BookOrbit theme (ForkThemeSync).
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
    final scope = UserAccountService().activeScopeKey;
    if (scope.isEmpty) return false;
    for (final a in UserAccountService().accounts) {
      if (a.scopeKey == scope) return a.backend.isBookOrbit;
    }
    return false;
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
    }
    return response;
  }

  static Future<http.Response> put(String body) async {
    final (api, account) = await _require();
    await _deviceLoad;
    _checkAccount(account);
    final device = _device;
    if (device != null) {
      final payload = jsonDecode(body) as Map<String, dynamic>;
      payload['device'] = device.toJson();
      body = jsonEncode(payload);
    }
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

  static Future<List<ForkSettingsVersion>> versions() async {
    final (api, account) = await _require();
    final response = _note(
      await api.forkSettingsSyncVersions().timeout(const Duration(seconds: 8)),
      account,
    );
    if (response.statusCode != 200) {
      throw StateError('Settings copies HTTP ${response.statusCode}');
    }
    return ForkSettingsVersion.parseList(utf8.decode(response.bodyBytes));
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
  static bool staysLocal(String key) => staysLocalFor(key, active: active);

  static bool staysLocalFor(String key, {required bool active}) =>
      active &&
      (kForkBoThemeOwnedSettings.contains(key) ||
          kForkBoPhoneSettings.contains(key));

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
