import 'dart:convert';

/// The private server a Lectern release signs in to, so the people it is for
/// never type an address. The release build passes it in scrambled
/// (scripts/fork/scramble_server.py); builds without it have none, and the
/// login screen asks for an address as before.
///
/// Scrambling only keeps the address out of a text search of the APK. Do not
/// show or log it before sign-in.
abstract final class ForkHomeServer {
  static const _built = String.fromEnvironment('LECTERN_HOME');
  static const _keyLength = 16;

  static String? _url = unscramble(_built);

  /// The host with any scheme and port around it, built once: every log line
  /// goes through [hideIn].
  static RegExp? _host = _hostPattern(_url);

  static RegExp? _hostPattern(String? url) => url == null
      ? null
      : RegExp(
          '(https?://)?${RegExp.escape(Uri.parse(url).host)}(:\\d+)?',
          caseSensitive: false,
        );

  /// Full address with its scheme, or null when this build has none.
  static String? get url => _url;

  /// For tests: stands in for what the release build passes.
  static set debugUrl(String? value) {
    _url = value;
    _host = _hostPattern(value);
  }

  /// Reverses `scramble` in scripts/fork/scramble_server.py. Null for
  /// anything that does not give an https address back.
  static String? unscramble(String scrambled) {
    if (scrambled.isEmpty) return null;
    try {
      final bytes = base64Url.decode(base64Url.normalize(scrambled));
      if (bytes.length <= _keyLength) return null;
      final address = utf8.decode([
        for (var i = 0; i < bytes.length - _keyLength; i++)
          bytes[_keyLength + i] ^ bytes[i % _keyLength] ^ ((i * 31 + 7) & 0xFF),
      ]);
      final uri = Uri.tryParse(address);
      return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
          ? address
          : null;
    } on FormatException {
      return null;
    }
  }

  /// Whether [serverUrl] is the private server. Not for an http address: the
  /// card hides the scheme, so it must never stand for an unencrypted sign-in.
  static bool matches(String serverUrl) {
    final home = _url;
    if (home == null || serverUrl.trim().toLowerCase().startsWith('http:')) {
      return false;
    }
    String bare(String s) => s
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceFirst(RegExp(r'/+$'), '');
    return bare(serverUrl) == bare(home);
  }

  /// [text] with the private server's host taken out, for errors and logs:
  /// network exceptions name the host they failed to reach.
  static String hideIn(String text) {
    final host = _host;
    return host == null ? text : text.replaceAll(host, '[private-server]');
  }
}
