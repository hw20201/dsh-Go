import 'dart:convert';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';

/// One saved direct DSH host: a server URL, reached the way DSH Mobile does
/// (plain HTTP/WebSocket to the server, no SSH, no relay). Persisted as JSON
/// in SharedPreferences (no secrets); the launch token and any Basic Auth
/// password live in the [SecretStore] under [DirectSecrets] keys.
class DirectHostConfig {
  const DirectHostConfig({required this.id, required this.name, required this.baseUri, this.basicAuthUser});

  /// Stable id (`direct-<hex>`); also the secret-store namespace.
  final String id;

  /// What the person calls it ("家里的服务器", "srv-main 直连").
  final String name;

  /// Server address, e.g. `https://example.com/dsh/` or
  /// `http://100.116.80.16:3080`. A trailing slash is trimmed.
  final String baseUri;

  /// Username for the server's HTTP Basic Auth (an nginx `auth_basic` user),
  /// if any. The password lives in the secret store; null means no Basic Auth.
  final String? basicAuthUser;

  /// Older forms also accepted query strings and user info. Never forward
  /// those as part of a workspace address.
  Uri get uri => _address(baseUri)!;

  static Uri? _address(String text, {bool legacy = true}) {
    final url = Uri.tryParse(text.trim());
    if (url == null || (url.scheme != 'https' && url.scheme != 'http') || url.host.isEmpty) return null;
    if (!legacy && (url.userInfo.isNotEmpty || url.hasQuery || url.hasFragment)) return null;
    final mount = url.path.replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('${url.origin}$mount');
  }

  /// The origin alone may be reused to add a sibling workspace, never credentials.
  String? get origin => _address(baseUri)?.origin;

  /// Keep the mount visible, even for legacy entries named after their domain.
  String get displayAddress {
    final url = _address(baseUri);
    return url == null ? '' : '$url/';
  }

  /// Normalize only the trailing slash. The path is part of the workspace identity.
  static Uri? parseAddress(String raw, {String? initialOrigin}) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('/')) {
      if (initialOrigin == null || text.startsWith('//')) return null;
      text = '$initialOrigin$text';
    } else if (!text.contains('://')) {
      text = 'https://$text';
    }
    return _address(text, legacy: false);
  }

  /// Fields that require a new connection when they change (a rename doesn't).
  String get connectionKey => [uri.toString(), basicAuthUser ?? ''].join('\u0000');

  DirectHostConfig copyWith({String? name, String? baseUri, String? Function()? basicAuthUser}) => DirectHostConfig(
    id: id,
    name: name ?? this.name,
    baseUri: baseUri ?? this.baseUri,
    basicAuthUser: basicAuthUser != null ? basicAuthUser() : this.basicAuthUser,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'baseUri': baseUri,
    if (basicAuthUser != null) 'basicAuthUser': basicAuthUser,
  };

  static String newId([math.Random? random]) {
    final r = random ?? math.Random.secure();
    final hex = List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return 'direct-$hex';
  }

  static DirectHostConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final baseUri = raw['baseUri'];
    if (id is! String || id.isEmpty || name is! String || baseUri is! String || baseUri.isEmpty) return null;
    final address = _address(baseUri);
    if (address == null) return null;
    final basicAuthUser = raw['basicAuthUser'];
    return DirectHostConfig(
      id: id,
      name: name,
      baseUri: address.toString(),
      basicAuthUser: basicAuthUser is String && basicAuthUser.isNotEmpty ? basicAuthUser : null,
    );
  }
}

/// The secrets of one direct host: the DSH launch token and, when the server
/// sits behind HTTP Basic Auth, that password. Never in SharedPreferences.
class DirectSecrets {
  const DirectSecrets({this.token, this.basicAuthPassword, this.sessionCookie});

  /// DSH launch token (the `?token=` the server prints on start).
  final String? token;

  /// Password for [DirectHostConfig.basicAuthUser], if any.
  final String? basicAuthPassword;

  /// Session cookie minted by `GET /?token=<launch token>` (see [DshCookie]):
  /// bound to this host's authority, valid for 30 days by default, and it
  /// survives `dsh web` restarts while the launch token changes every start.
  /// A bearer credential like the token: secure storage only, never logged.
  final DshCookie? sessionCookie;

  static String tokenKey(String hostId) => 'direct.$hostId.token';
  static String basicAuthPasswordKey(String hostId) => 'direct.$hostId.basicAuthPassword';
  static String sessionCookieKey(String hostId) => 'direct.$hostId.sessionCookie';

  /// The server scopes cookies by authority. We also bind them to a mount
  /// so that a late write for a previous address can't log in to its sibling.
  static String encodeSessionCookie(DshCookie cookie, {String? connectionKey}) =>
      jsonEncode({...cookie.toJson(), 'workspace': ?connectionKey});

  /// Parses a stored session cookie; null when the value is missing,
  /// malformed, or not a `dsh-auth-` cookie, so a corrupt entry can never
  /// log in as something else.
  static DshCookie? tryParseSessionCookie(String? raw, {String? connectionKey}) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! Map<String, Object?>) return null;
      // Existing installations only have the per-id key. Keep those cookies
      // until the endpoint changes or a login replaces them.
      final scope = parsed['workspace'];
      if (scope != null && scope != connectionKey) return null;
      final cookie = DshCookie.fromJson(parsed);
      if (!cookie.name.startsWith('dsh-auth-') || cookie.value.isEmpty || cookie.authority.isEmpty) return null;
      return cookie;
    } catch (_) {
      return null;
    }
  }
}
