part of '../login_screen.dart';

/// The login screen opens on BookOrbit and hides upstream's server type
/// picker and its "BookOrbit support is new" notice.
const kForkBookOrbitLogin = true;

/// Whether the login screen signs in to the private server ([on]), with what
/// its form held while another server's form is open.
class _ForkLoginHome {
  _ForkLoginHome(this.on);

  bool on;
  Map<String, String> headers = const {};
  String username = '';
}

extension _ForkLoginBackend on _LoginScreenState {
  /// Upstream's `_buildBackendPicker` selection change, for the fork link.
  void _forkPickBackend(ServerBackend picked) {
    if (picked == _backend) return;
    // ignore: invalid_use_of_protected_member
    setState(() {
      _backend = picked;
      _oidcConfig = null;
      _loginError = null;
      _apiKeyController.clear();
    });
    _revalidateServer();
  }

  /// The card's heading names the server type, since the picker is gone.
  String _forkConnectLabel(String upstream) => kForkBookOrbitLogin
      ? ForkLoginBackendLink.connectLabel(_backend)
      : upstream;

  /// Whether the screen opens on the private server: this build has one, and
  /// nothing asks for another (an account to sign in again, the server in
  /// use when adding an account, or the one last signed in to).
  bool _forkOpensPrivate() {
    if (AppPlatform.isWeb || ForkHomeServer.url == null) return false;
    final auth = context.read<AuthProvider>();
    final account = widget.prefillAccount;
    final requested = widget.prefillServerUrl ?? '';
    if (account != null) {
      return account.backend.isBookOrbit &&
          ForkHomeServer.matches(account.serverUrl);
    }
    if (requested.isNotEmpty) {
      return auth.backend.isBookOrbit && ForkHomeServer.matches(requested);
    }
    final last = auth.isAuthenticated ? '' : auth.serverUrl ?? '';
    return last.isEmpty ||
        (auth.backend.isBookOrbit && ForkHomeServer.matches(last));
  }

  /// Keeps the card and the server it names together, whoever fills in the
  /// hidden address: a saved account can bring another server.
  void _forkPrefilling(String serverUrl) {
    _forkHome.on =
        !AppPlatform.isWeb &&
        _backend.isBookOrbit &&
        ForkHomeServer.matches(serverUrl);
  }

  /// Points the hidden address field at the private server, unless a prefill
  /// already did.
  void _forkFillPrivate() {
    if (!_forkHome.on || _serverController.text.isNotEmpty) return;
    // ignore: invalid_use_of_protected_member
    setState(() => _backend = ServerBackend.bookorbit);
    _prefillLogin(ForkHomeServer.url!, _usernameController.text);
  }

  /// Switches between the private server and the form that asks for an
  /// address. Headers and credentials belong to one server, so they never
  /// carry over; a sign-in still waiting on its server check goes out empty.
  void _forkTogglePrivate() {
    final home = _forkHome;
    if (home.on) {
      home.headers = _collectHeaders();
      home.username = _usernameController.text;
    }
    // ignore: invalid_use_of_protected_member
    setState(() {
      home.on = !home.on;
      _setInitialHeaders(home.on ? home.headers : const {});
      _showAdvanced = false;
      _usernameController.text = home.on ? home.username : '';
      _passwordController.clear();
      _oidcConfig = null;
      _loginError = null;
      _protocol = 'https://';
      _apiKeyController.clear();
    });
    _serverController.clear();
    _forkFillPrivate();
  }

  Widget _forkPrivateHeader(ColorScheme cs) {
    return Column(
      children: [
        if (context.watch<AuthProvider>().isSignedOut) ...[
          _buildSignedOutSyncNote(cs),
          const SizedBox(height: 16),
        ],
        ForkPrivateServerHeader(
          unreachable: _serverError != null,
          checking: _serverChecking,
          onRetry: () {
            // ignore: invalid_use_of_protected_member
            setState(() {
              _serverChecking = true;
              _loginError = null;
            });
            _checkServer();
          },
        ),
      ],
    );
  }

  /// The sign-in error to show. On the private server an unreachable server
  /// is already on the card, and technical detail would name the address.
  String? _forkShownError() {
    final error = _loginError;
    if (!_forkHome.on || error == null) return error;
    if (error == _serverError) return null;
    return ForkHomeServer.hideIn(error) == error
        ? error
        : ForkHomeServer.hideIn(error.split('\n\n').first);
  }

  Widget _forkBackendLink() {
    if (!kForkBookOrbitLogin) return const SizedBox.shrink();
    final busy = _isConnecting || _isOidcLoading;
    return Column(
      children: [
        if (!AppPlatform.isWeb && ForkHomeServer.url != null)
          ForkPrivateServerLink(
            private: _forkHome.on,
            onTap: busy ? null : _forkTogglePrivate,
          ),
        if (!_forkHome.on)
          ForkLoginBackendLink(
            backend: _backend,
            onPick: busy ? null : _forkPickBackend,
          ),
      ],
    );
  }
}
