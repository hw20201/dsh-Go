import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

import '../../l10n/l10n.dart';
import '../link_status.dart';
import 'direct_host_config.dart';

/// Logs in to the `dsh web` at the saved server address.
///
/// Exactly one of [token] and [cookie] must be given: the stored session
/// cookie ([DshCookie], minted by `GET /?token=<launch token>`) when one is
/// available — it survives `dsh web` restarts, the launch token does not —
/// otherwise the launch token, which mints a fresh cookie.
typedef DirectClientConnector = Future<DshClient> Function({
  required Uri baseUri,
  String? token,
  DshCookie? cookie,
  DshBasicAuth? basicAuth,
});

/// Returns a newly saved token after a rejected login, or null if it cannot
/// be refreshed by the caller.
typedef DirectTokenRefresher = Future<String?> Function(String rejectedToken);

/// Persists a session cookie a token login minted, so the next connect can
/// use it instead of the launch token. Null for links that must not persist
/// (the "测试连接" probe).
typedef DirectSessionCookieSaver = Future<void> Function(DshCookie cookie);

Future<DshClient> _defaultConnector({
  required Uri baseUri,
  String? token,
  DshCookie? cookie,
  DshBasicAuth? basicAuth,
}) => DshClient.connect(
  baseUri: baseUri,
  token: token,
  cookie: cookie,
  basicAuth: basicAuth,
  backgroundLists: true,
  startMux: false,
);

/// A direct DSH host: plain HTTP/WebSocket to the server, the way DSH Mobile
/// connects (no SSH, no relay). The server's launch token logs in; an nginx
/// `auth_basic` in front of it is sent as HTTP Basic Auth.
///
/// Lists parse on a worker ([DshClient.backgroundLists]), so a reconnect
/// after the app comes back does not parse JSON on the UI thread.
class DirectHostLink implements HostLink {
  // Preserve the public named arguments while keeping their backing fields private.
  DirectHostLink({
    required DirectHostConfig config,
    required Future<DirectSecrets> Function() loadSecrets,
    DirectClientConnector? connectClient,
    DirectTokenRefresher? refreshToken,
    DirectSessionCookieSaver? saveSessionCookie,
    Stream<void>? kicks,
    Backoff? backoff,
    this.retryFirstOpen = true,
    // ignore: prefer_initializing_formals
  }) : _config = config,
       // ignore: prefer_initializing_formals
       _loadSecrets = loadSecrets,
       // ignore: prefer_initializing_formals
       _refreshToken = refreshToken,
       // ignore: prefer_initializing_formals
       _saveSessionCookie = saveSessionCookie,
       _connectClient = connectClient ?? _defaultConnector,
       _backoff = backoff ?? Backoff() {
    _kickSub = kicks?.listen((_) => kick());
  }

  DirectHostConfig _config;
  final Future<DirectSecrets> Function() _loadSecrets;
  final DirectClientConnector _connectClient;
  final DirectTokenRefresher? _refreshToken;
  final DirectSessionCookieSaver? _saveSessionCookie;
  final Backoff _backoff;

  /// False for "测试连接": report the first failure instead of retrying.
  final bool retryFirstOpen;

  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  final _delay = InterruptibleDelay();
  StreamSubscription<void>? _kickSub;
  StreamSubscription<DshConnectionState>? _muxSub;
  HostLinkStatus _status = HostLinkStatus.idle;
  DshClient? _client;
  Future<DshClient>? _opening;
  bool _closed = false;
  bool _recovering = false;

  DirectHostConfig get config => _config;

  /// The server address + the token this link connected with (for the island
  /// launch URL); null while not connected. In memory only, like the SSH
  /// link's endpoint token.
  (String baseUri, String token)? get islandTarget => _token == null ? null : (_config.baseUri, _token!);

  String? _token;

  /// Takes a rename (or a Basic Auth user) without touching the connection;
  /// a new address needs a new link (the provider watches [DirectHostConfig.connectionKey]).
  void updateConfig(DirectHostConfig next) {
    _config = _config.copyWith(name: next.name, basicAuthUser: () => next.basicAuthUser);
  }

  @override
  HostLinkStatus get status => _status;

  @override
  DshClient? get currentClient => _status.isConnected ? _client : null;

  @override
  Stream<HostLinkStatus> get statuses => _statuses.stream;

  @override
  Stream<DshClient> get clients => _clients.stream;

  void _emit(HostLinkStatus next) {
    if (_closed && next.phase != HostLinkPhase.idle) return;
    _status = next;
    _statuses.add(next);
  }

  void _checkOpen() {
    if (_closed) throw StateError('link closed');
  }

  @override
  Future<DshClient> open() {
    if (_closed) return Future.error(StateError('link closed'));
    final client = _client;
    if (client != null && _status.isConnected) return Future.value(client);
    return _opening ??= _openFirst().whenComplete(() => _opening = null);
  }

  Future<DshClient> _openFirst() async {
    _backoff.reset();
    _emit(const HostLinkStatus(HostLinkPhase.connecting, step: HostLinkStep.connect));
    try {
      return await _connectOnce();
    } on HostLinkError catch (e) {
      if (!e.retryable || !retryFirstOpen) {
        _fail(e);
        rethrow;
      }
      return _recover(e);
    } catch (e) {
      final error = HostLinkError(
        HostLinkErrorKind.other,
        appL10n.commonConnectionFailed,
        detail: '$e',
        retryable: true,
      );
      if (!retryFirstOpen) {
        _fail(error);
        throw error;
      }
      return _recover(error);
    }
  }

  void _fail(HostLinkError error) {
    _emit(HostLinkStatus(HostLinkPhase.failed, step: _status.step, completed: _status.completed, error: error));
  }

  /// One full attempt: log in with the stored session cookie when there is
  /// one (it survives `dsh web` restarts), otherwise with the saved launch
  /// token (and Basic Auth, if the server sits behind one). A rejected
  /// cookie falls back to the token, which mints a fresh cookie.
  Future<DshClient> _connectOnce() async {
    final secrets = await _loadSecrets();
    _checkOpen();
    var token = secrets.token?.trim();
    if (token == null || token.isEmpty) {
      throw HostLinkError(HostLinkErrorKind.loginFailed, appL10n.remoteErrDirectTokenMissing, retryable: false);
    }
    final user = _config.basicAuthUser;
    final basicAuth = user == null || user.isEmpty ? null : (username: user, password: secrets.basicAuthPassword ?? '');
    late DshClient client;
    try {
      final cookie = _usableCookie(secrets);
      if (cookie != null) {
        try {
          client = await _connectClient(baseUri: _config.uri, cookie: cookie, basicAuth: basicAuth);
        } on DshHttpException catch (e) {
          // Only a rejected cookie falls back to the token; anything else
          // (a network failure, a 403, Basic Auth) fails as a token login
          // would, without spending the token attempt.
          if (e.statusCode != 401) rethrow;
          final connected = await _connectWithToken(token, basicAuth);
          client = connected.client;
          token = connected.token;
        }
      } else {
        final connected = await _connectWithToken(token, basicAuth);
        client = connected.client;
        token = connected.token;
      }
    } on DshHttpException catch (e) {
      throw HostLinkError(
        HostLinkErrorKind.loginFailed,
        e.statusCode == 401 ? appL10n.remoteErrDshTokenRejected : appL10n.remoteErrDshSignIn,
        detail: e.statusCode == 401 ? null : '$e',
        retryable: false,
      );
    } on DshException catch (e) {
      throw HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrDirectUnreachable,
        detail: '$e',
        retryable: true,
      );
    }
    if (_closed) {
      await client.close().catchError((_) {});
      throw StateError('link closed');
    }
    _token = token;
    final existing = _client;
    _client = client;
    _watchMux(client);
    if (existing != null) {
      _clients.add(client);
      unawaited(existing.close().catchError((_) {}));
    }
    _emit(HostLinkStatus(HostLinkPhase.connected, completed: HostLinkStep.values.toSet(), detail: _config.baseUri));
    return client;
  }

  /// Logs in with the launch token, refreshing it once through the
  /// associated Remote Host when the server rejects it. Returns the client
  /// and the token it connected with (the refreshed one, when it applied).
  Future<({DshClient client, String token})> _connectWithToken(String token, DshBasicAuth? basicAuth) async {
    try {
      final client = await _connectClient(baseUri: _config.uri, token: token, basicAuth: basicAuth);
      await _saveMintedCookie(client);
      return (client: client, token: token);
    } on DshHttpException catch (e) {
      if (e.statusCode != 401 || _refreshToken == null) rethrow;
      // Only a rejected launch token triggers a single refresh; HTTP Basic
      // Auth failures still fail if the trusted Host has no newer token.
      final String? refreshed;
      try {
        refreshed = await _refreshToken(token);
      } on HostLinkError catch (error) {
        // A credential query is attempted once per rejected login, even if
        // its Remote link reported a retryable connection failure.
        throw HostLinkError(error.kind, error.message, detail: error.detail);
      } catch (_) {
        throw HostLinkError(
          HostLinkErrorKind.loginFailed,
          appL10n.remoteErrDshTokenRejected,
          detail: 'DIRECT_CONFIG_REFRESH_FAILED',
        );
      }
      _checkOpen();
      if (refreshed == null || refreshed.isEmpty || refreshed == token) rethrow;
      final client = await _connectClient(baseUri: _config.uri, token: refreshed, basicAuth: basicAuth);
      await _saveMintedCookie(client);
      return (client: client, token: refreshed);
    }
  }

  /// Persists the session cookie a token login minted, so the next connect
  /// can use it instead of the launch token. Best effort: a failed save
  /// only means the next connect logs in with the token again.
  Future<void> _saveMintedCookie(DshClient client) async {
    final save = _saveSessionCookie;
    if (save == null) return;
    DshCookie? minted;
    try {
      minted = client.connection.cookie;
    } on StateError {
      // A connector returning a non-HTTP carrier has no cookie to save.
      return;
    }
    if (minted == null) return;
    try {
      await save(minted);
    } catch (_) {
      // Best effort (see above).
    }
  }

  /// The stored session cookie when it can still log in to this host: not
  /// expired, and bound to this host's authority. Anything else falls back
  /// to the launch token, which mints a fresh cookie.
  DshCookie? _usableCookie(DirectSecrets secrets) {
    final cookie = secrets.sessionCookie;
    if (cookie == null || cookie.name.isEmpty || cookie.value.isEmpty) return null;
    if (cookie.isExpiredAt(DateTime.now())) return null;
    if (cookie.authority != _authorityOf(_config.uri)) return null;
    return cookie;
  }

  /// `host:port` the cookie is bound to, the same rule `DshConnection`
  /// uses: the default port for the scheme is omitted.
  static String _authorityOf(Uri uri) {
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    final defaultPort = uri.scheme == 'https' ? 443 : 80;
    return uri.hasPort && uri.port != defaultPort ? '$host:${uri.port}' : host;
  }

  void _watchMux(DshClient client) {
    unawaited(_muxSub?.cancel());
    _muxSub = client.mux.states.listen((state) {
      if (state == DshConnectionState.unauthorized && identical(client, _client)) {
        _lost(HostLinkError(HostLinkErrorKind.loginFailed, appL10n.remoteErrDshSignInExpired, retryable: true));
      }
    });
  }

  void _lost(HostLinkError reason) {
    if (_closed || _recovering || _status.phase == HostLinkPhase.failed) return;
    if (_status.phase != HostLinkPhase.connected) return;
    unawaited(_recover(reason).then((_) {}, onError: (_) {}));
  }

  /// Reconnect loop with backoff. Resolves with the (possibly new) client.
  Future<DshClient> _recover(HostLinkError reason) async {
    _recovering = true;
    var last = reason;
    try {
      while (!_closed) {
        if (_backoff.exhausted) {
          final error = HostLinkError(
            last.kind,
            last.message,
            detail: [if (last.detail != null) last.detail!, appL10n.remoteRetryCount(_backoff.attempt)].join('\n'),
            retryable: true,
            diagnosticCode: last.diagnosticCode,
          );
          _fail(error);
          throw error;
        }
        final delay = _backoff.next();
        _emit(
          HostLinkStatus(
            HostLinkPhase.reconnecting,
            attempt: _backoff.attempt,
            error: last,
            nextRetryAt: DateTime.now().add(delay),
          ),
        );
        await _delay.wait(delay);
        if (_closed) break;
        try {
          final client = await _connectOnce();
          _backoff.reset();
          return client;
        } on HostLinkError catch (e) {
          if (_closed) break;
          if (!e.retryable) {
            _fail(e);
            rethrow;
          }
          last = e;
        } catch (e) {
          if (_closed) break;
          last = HostLinkError(HostLinkErrorKind.other, appL10n.commonConnectionFailed, detail: '$e', retryable: true);
        }
      }
      throw StateError('link closed');
    } finally {
      _recovering = false;
    }
  }

  @override
  void kick() {
    if (_closed) return;
    switch (_status.phase) {
      case HostLinkPhase.connected:
        // The mux heals a dropped socket by itself; a kick only matters when
        // it is already waiting (a network change under a reconnecting mux).
        break;
      case HostLinkPhase.reconnecting:
        _backoff.reset();
        _delay.skip();
      case HostLinkPhase.failed:
        if (_status.error?.retryable ?? false) retry();
      case HostLinkPhase.idle || HostLinkPhase.connecting:
        break;
    }
  }

  @override
  void retry() {
    if (_closed || _status.isBusy && _status.phase != HostLinkPhase.reconnecting) return;
    if (_status.phase == HostLinkPhase.reconnecting) {
      _backoff.reset();
      _delay.skip();
      return;
    }
    if (_status.phase == HostLinkPhase.failed || _status.phase == HostLinkPhase.idle) {
      unawaited(open().then((_) {}, onError: (_) {}));
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _emit(HostLinkStatus.idle);
    _closed = true;
    _delay.cancel();
    await _kickSub?.cancel();
    await _muxSub?.cancel();
    _token = null;
    final client = _client;
    _client = null;
    if (client != null) await client.close().catchError((_) {});
    await _statuses.close();
    await _clients.close();
  }
}
