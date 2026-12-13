part of '../api_service.dart';

// Fork-owned: the BookOrbit end of settings sync (`/absorb-settings-sync`),
// used by ForkBoSettingsSync (fork/settings_sync_bookorbit.dart) in place of
// the WebDAV file. A `part` of api_service.dart so it can use the service's
// request helpers and their token refresh. See FORK_NOTES.md.

extension ForkBookOrbitSettingsSyncApi on BookOrbitApiService {
  /// The stored settings as the WebDAV file would hold them, so the sync
  /// service reads both the same way: 200 with the JSON, 404 when nothing is
  /// stored, and the server's own status and body otherwise. Network failures
  /// throw, as the WebDAV request would.
  Future<http.Response> forkSettingsSyncGet() =>
      _forkSettingsSyncRead('/absorb-settings-sync', unwrapSettings: true);

  Future<http.Response> forkSettingsSyncVersions() =>
      _forkSettingsSyncRead('/absorb-settings-sync/versions');

  Future<http.Response> forkSettingsSyncVersion(int id) =>
      _forkSettingsSyncRead(
        '/absorb-settings-sync/versions/$id',
        unwrapSettings: true,
      );

  /// The server refuses the newest copy, the one devices sync from.
  Future<http.Response> forkSettingsSyncDeleteVersion(int id) async {
    try {
      await _boDelete('/absorb-settings-sync/versions/$id');
      return http.Response.bytes(const [], 204);
    } on _BoHttpError catch (e) {
      return http.Response.bytes(utf8.encode(e.body), e.status);
    }
  }

  Future<http.Response> _forkSettingsSyncRead(
    String path, {
    bool unwrapSettings = false,
  }) async {
    try {
      final res = await _boGet(path);
      final body = unwrapSettings ? (res is Map ? res['settings'] : null) : res;
      if (unwrapSettings && body is! Map) {
        return http.Response.bytes(const [], 404);
      }
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    } on _BoHttpError catch (e) {
      return http.Response.bytes(utf8.encode(e.body), e.status);
    }
  }

  /// Stores [body], the JSON the sync service would have written to WebDAV.
  Future<http.Response> forkSettingsSyncPut(String body) async {
    try {
      await _boPut('/absorb-settings-sync', {'settings': jsonDecode(body)});
      return http.Response.bytes(const [], 204);
    } on _BoHttpError catch (e) {
      return http.Response.bytes(utf8.encode(e.body), e.status);
    }
  }
}
