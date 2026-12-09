import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../remote/secret_store.dart';
import '../remote/direct/direct_host_config.dart';
import '../remote/ssh/ssh_host_config.dart';
import '../remote/ssh/ssh_transport.dart';
import 'sessions_state.dart';
import 'read_list_epoch.dart';

export '../remote/link_status.dart' show HostLinkStatus, HostLinkPhase, HostLinkStep, HostLinkError, HostLinkErrorKind;
export '../remote/ssh/ssh_transport.dart' show PresentedHostKey;
export '../remote/direct/direct_host_config.dart';
export '../remote/ssh/ssh_host_config.dart';

/// Host identifiers. Relay is retained only to decode historical saved references.
enum HostKind { local, ssh, relay, direct }

/// Identifies the local engine or a saved SSH/direct host. Equality is by
/// kind + id. Legacy relay references retain their cached display name, but
/// cannot open a connection or become the active host.
class HostRef {
  const HostRef._(this.kind, this.id, [this.name]);

  static const local = HostRef._(HostKind.local, 'local');

  const HostRef.ssh(String id) : this._(HostKind.ssh, id);

  const HostRef.relay(String id, {String? name}) : this._(HostKind.relay, id, name);

  const HostRef.direct(String id) : this._(HostKind.direct, id);

  final HostKind kind;
  final String id;
  final String? name;

  bool get isLocal => kind == HostKind.local;

  String encode() => jsonEncode({'kind': kind.name, 'id': id, if (name != null) 'name': name});

  static HostRef decode(String? raw) {
    if (raw == null || raw.isEmpty) return local;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return local;
      final id = map['id'];
      final name = map['name'];
      if (id is! String || id.isEmpty) return local;
      return switch (map['kind']) {
        'ssh' => HostRef.ssh(id),
        'relay' => HostRef.relay(id, name: name is String ? name : null),
        'direct' => HostRef.direct(id),
        _ => local,
      };
    } catch (_) {
      return local;
    }
  }

  @override
  bool operator ==(Object other) => other is HostRef && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => 'HostRef(${kind.name}:$id)';
}

/// Chat-header label for a connection: "本机", "电脑 · SSH", "家里的 Mac · 远程".
String hostLabel(HostKind kind, String? name) => switch (kind) {
  HostKind.local => appL10n.commonThisPhone,
  HostKind.ssh => '${_short(name ?? appL10n.stateSshHost)} · SSH',
  HostKind.relay => appL10n.stateHostRemoteLabel(_short(name ?? appL10n.commonRemoteHost)),
  HostKind.direct => '${_short(name ?? appL10n.stateDirectHost)} · ${appL10n.stateDirect}',
};

String _short(String name) {
  final t = name.trim();
  return t.length <= 14 ? t : '${t.substring(0, 13)}…';
}

// ── Secrets ──────────────────────────────────────────────────────────────────

/// Keystore-backed in the app; tests override with [MemorySecretStore].
final secretStoreProvider = Provider<SecretStore>((ref) => SecureSecretStore());

// ── Saved SSH hosts ──────────────────────────────────────────────────────────

class HostsState {
  const HostsState({this.ssh = const [], this.direct = const [], this.loaded = false, this.readError});

  final List<SshHostConfig> ssh;
  final List<DirectHostConfig> direct;
  final bool loaded;
  final AsyncError<Never>? readError;

  SshHostConfig? sshById(String id) {
    for (final h in ssh) {
      if (h.id == id) return h;
    }
    return null;
  }

  DirectHostConfig? directById(String id) {
    for (final h in direct) {
      if (h.id == id) return h;
    }
    return null;
  }

  /// The direct entry for this server address, if one was saved. The
  /// comparison uses the normalized dial address, so a trailing slash or a
  /// different textual form of the same URL still matches.
  DirectHostConfig? directByUri(Uri uri) {
    // Normalize the query the same way [DirectHostConfig.uri] normalizes a
    // saved address, so a trailing slash on either side still matches.
    var text = uri.toString();
    while (text.endsWith('/')) {
      text = text.substring(0, text.length - 1);
    }
    final normalized = Uri.parse(text);
    for (final h in direct) {
      if (h.uri == normalized) return h;
    }
    return null;
  }


}

/// Saved SSH hosts: configs in SharedPreferences, secrets in [SecretStore].
class HostsController extends Notifier<HostsState> {
  static const prefsKey = 'remote_ssh_hosts';
  static const directPrefsKey = 'remote_direct_hosts';

  SecretStore get _secrets => ref.read(secretStoreProvider);
  Future<void>? _loadAttempt;
  Future<void> _directWrites = Future.value();

  // Token refresh, edits and deletion share a queue, so a late secure-storage
  // write cannot restore credentials after a host has been removed.
  Future<T> _writeDirect<T>(Future<T> Function() action) {
    final result = _directWrites.then((_) => action());
    _directWrites = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @override
  HostsState build() {
    _loadAttempt = _load();
    return const HostsState();
  }

  /// Shares the current read. A failed read is retried on the next request.
  Future<void> get ready => _loadAttempt ??= _load();

  Future<void> _load() async {
    final owner = ref;
    final String? raw;
    final String? directRaw;
    try {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(prefsKey);
      directRaw = prefs.getString(directPrefsKey);
    } catch (error, stack) {
      // An unreadable store may still contain hosts. Keep that distinct from a missing host.
      if (owner.mounted) {
        _loadAttempt = null;
        state = HostsState(readError: AsyncError(error, stack));
      }
      return;
    }

    final hosts = <SshHostConfig>[];
    var direct = const <DirectHostConfig>[];
    try {
      if (raw != null) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            try {
              final host = SshHostConfig.fromJson(item);
              if (host != null) hosts.add(host);
            } catch (_) {
              // Skip an invalid entry without discarding other SSH hosts.
            }
          }
        }
      }
    } catch (_) {
      // Keep corrupt SSH JSON from skipping the independent Direct list.
    }
    try {
      if (directRaw != null) {
        final list = jsonDecode(directRaw);
        if (list is List) direct = list.map(DirectHostConfig.fromJson).whereType<DirectHostConfig>().toList();
      }
    } catch (_) {
      // Keep the existing fallback for corrupt JSON in a readable store.
    }
    if (owner.mounted) state = HostsState(ssh: hosts, direct: direct, loaded: true);
  }

  Future<bool> _waitForSnapshot() async {
    final owner = ref;
    await ready;
    return owner.mounted && state.loaded;
  }

  Future<bool> _persist(List<SshHostConfig> hosts) async {
    state = HostsState(ssh: List.unmodifiable(hosts), direct: state.direct, loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(prefsKey, jsonEncode([for (final h in hosts) h.toJson()]));
    } catch (_) {
      return false;
    }
  }

  Future<bool> _persistDirect(List<DirectHostConfig> hosts) async {
    state = HostsState(ssh: state.ssh, direct: List.unmodifiable(hosts), loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(directPrefsKey, jsonEncode([for (final h in hosts) h.toJson()]));
    } catch (_) {
      return false;
    }
  }

  /// Adds or replaces [config]. With [secrets], stores the one matching the
  /// auth method and deletes the other kind, so a host never keeps a stale
  /// password next to its key.
  /// Returns the preferences write result. A false result does not undo the
  /// in-memory config or any completed secret operations.
  Future<bool> saveSsh(SshHostConfig config, {SshSecrets? secrets}) async {
    if (!await _waitForSnapshot()) return false;
    return _saveLoaded(config, secrets: secrets);
  }

  Future<bool> _saveLoaded(SshHostConfig config, {SshSecrets? secrets}) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    if (secrets != null) await _writeSecrets(config, secrets);
    final hosts = [...state.ssh];
    final index = hosts.indexWhere((h) => h.id == config.id);
    if (index >= 0) {
      hosts[index] = config;
    } else {
      hosts.add(config);
    }
    return _persist(hosts);
  }

  Future<void> _writeSecrets(SshHostConfig config, SshSecrets secrets) async {
    final id = config.id;
    Future<void> put(String key, String? value) async {
      if (value == null || value.isEmpty) {
        await _secrets.delete(key);
      } else {
        await _secrets.write(key, value);
      }
    }

    if (config.auth == SshAuthMethod.password) {
      await put(SshSecrets.passwordKey(id), secrets.password);
      await _secrets.delete(SshSecrets.privateKeyKey(id));
      await _secrets.delete(SshSecrets.passphraseKey(id));
    } else {
      await put(SshSecrets.privateKeyKey(id), secrets.privateKey?.trim());
      await put(SshSecrets.passphraseKey(id), secrets.passphrase);
      await _secrets.delete(SshSecrets.passwordKey(id));
    }
    // A failure writing the credential the person just entered must be
    // reported as that failure, not hidden behind unrelated token cleanup.
    await put(
      SshSecrets.attachTokenKey(id),
      config.dshMode == SshDshMode.attachOnly ? secrets.attachToken?.trim() : null,
    );
  }

  /// Editors need a complete read before writing the loaded credentials back.
  Future<SshSecrets> loadSecrets(String id, {bool throwOnReadError = false}) async {
    Future<String?> get(String key) async {
      try {
        return await _secrets.read(key);
      } catch (_) {
        if (throwOnReadError) rethrow;
        return null;
      }
    }

    return SshSecrets(
      password: await get(SshSecrets.passwordKey(id)),
      privateKey: await get(SshSecrets.privateKeyKey(id)),
      passphrase: await get(SshSecrets.passphraseKey(id)),
      attachToken: await get(SshSecrets.attachTokenKey(id)),
    );
  }

  /// Removes the host and its secrets; switches back to 本机 if it was active.
  /// Returns whether the host list was saved; credential cleanup remains best effort.
  Future<bool> removeSsh(String id) async {
    if (!await _waitForSnapshot()) return false;
    final saved = await _persist([...state.ssh.where((h) => h.id != id)]);
    for (final key in [
      SshSecrets.passwordKey(id),
      SshSecrets.privateKeyKey(id),
      SshSecrets.passphraseKey(id),
      SshSecrets.attachTokenKey(id),
    ]) {
      try {
        await _secrets.delete(key);
      } catch (_) {}
    }
    unawaited(ref.read(activeHostProvider.notifier).forget((h) => h == HostRef.ssh(id)));
    return saved;
  }

  /// Adds or replaces [config]. With [secrets], stores the token and the
  /// Basic Auth password (an empty password clears it, so a host never keeps
  /// a stale credential next to a removed Basic Auth user).
  /// Returns the preferences write result.
  Future<bool> saveDirect(DirectHostConfig config, {DirectSecrets? secrets}) => _writeDirect(() async {
    if (!await _waitForSnapshot()) return false;
    ref.read(readListCredentialEpochProvider.notifier).advance();
    if (secrets != null) await _writeDirectSecrets(config, secrets);
    final hosts = [...state.direct];
    final index = hosts.indexWhere((h) => h.id == config.id);
    if (index >= 0) {
      hosts[index] = config;
    } else {
      hosts.add(config);
    }
    return _persistDirect(hosts);
  });

  /// Replaces only the launch token of an existing direct host. Unlike
  /// [saveDirect], this never touches the Basic Auth password, so a token
  /// refresh after a DSH restart cannot wipe a stored password.
  Future<bool> updateDirectToken(String id, String token, {DirectHostConfig? expected, bool Function()? isCurrent}) =>
      _writeDirect(() async {
        if (!await _waitForSnapshot()) return false;
        final current = state.directById(id);
        if (current == null ||
            (expected != null && !identical(expected, current)) ||
            (isCurrent != null && !isCurrent())) {
          return false;
        }
        final trimmed = token.trim();
        if (trimmed.isEmpty) return false;
        await _secrets.write(DirectSecrets.tokenKey(id), trimmed);
        ref.read(readListCredentialEpochProvider.notifier).advance();
        return true;
      });

  /// Replaces only the session cookie of an existing direct host, after a
  /// token login minted a fresh one. Unlike [saveDirect], this never touches
  /// the launch token or the Basic Auth password, so a cookie minted mid
  /// connect cannot wipe a stored password.
  Future<bool> updateDirectSessionCookie(
    String id,
    DshCookie cookie, {
    DirectHostConfig? expected,
    bool Function()? isCurrent,
  }) => _writeDirect(() async {
    if (!await _waitForSnapshot()) return false;
    final current = state.directById(id);
    if (current == null || (expected != null && !identical(expected, current)) || (isCurrent != null && !isCurrent())) {
      return false;
    }
    await _secrets.write(DirectSecrets.sessionCookieKey(id), DirectSecrets.encodeSessionCookie(cookie));
    ref.read(readListCredentialEpochProvider.notifier).advance();
    return true;
  });

  Future<void> _writeDirectSecrets(DirectHostConfig config, DirectSecrets secrets) async {
    Future<void> put(String key, String? value) async {
      if (value == null || value.isEmpty) {
        await _secrets.delete(key);
      } else {
        await _secrets.write(key, value);
      }
    }

    await put(DirectSecrets.tokenKey(config.id), secrets.token?.trim());
    await put(
      DirectSecrets.basicAuthPasswordKey(config.id),
      config.basicAuthUser == null ? null : secrets.basicAuthPassword,
    );
    // The session cookie is a cache, not a user-entered credential: a save
    // that does not mention it (the host form) leaves the
    // stored cookie alone instead of evicting it. It is only replaced after
    // a token login mints a fresh one (see [updateDirectSessionCookie]).
    final cookie = secrets.sessionCookie;
    if (cookie != null) {
      await _secrets.write(DirectSecrets.sessionCookieKey(config.id), DirectSecrets.encodeSessionCookie(cookie));
    }
  }

  /// Editors need a complete read before writing the loaded credentials back.
  Future<DirectSecrets> loadDirectSecrets(String id, {bool throwOnReadError = false}) async {
    Future<String?> get(String key) async {
      try {
        return await _secrets.read(key);
      } catch (_) {
        if (throwOnReadError) rethrow;
        return null;
      }
    }

    return DirectSecrets(
      token: await get(DirectSecrets.tokenKey(id)),
      basicAuthPassword: await get(DirectSecrets.basicAuthPasswordKey(id)),
      sessionCookie: DirectSecrets.tryParseSessionCookie(await get(DirectSecrets.sessionCookieKey(id))),
    );
  }

  /// Removes the host and its secrets; switches back to 本机 if it was active.
  /// Returns whether the host list was saved; credential cleanup remains best effort.
  Future<bool> removeDirect(String id) => _writeDirect(() async {
    if (!await _waitForSnapshot()) return false;
    final saved = await _persistDirect([...state.direct.where((h) => h.id != id)]);
    for (final key in [
      DirectSecrets.tokenKey(id),
      DirectSecrets.basicAuthPasswordKey(id),
      DirectSecrets.sessionCookieKey(id),
    ]) {
      try {
        await _secrets.delete(key);
      } catch (_) {}
    }
    unawaited(ref.read(activeHostProvider.notifier).forget((h) => h == HostRef.direct(id)));
    return saved;
  });

  /// Trust on first use: remembers the key the person accepted.
  Future<void> pinHostKey(String id, PresentedHostKey key) async {
    if (!await _waitForSnapshot()) return;
    final host = state.sshById(id);
    if (host == null) return;
    await _saveLoaded(host.copyWith(hostKeyType: () => key.type, hostKeyFingerprint: () => key.fingerprint));
  }

  /// Forgets the pinned key (after the person confirmed the machine changed).
  Future<void> resetHostKey(String id) async {
    if (!await _waitForSnapshot()) return;
    final host = state.sshById(id);
    if (host == null) return;
    await _saveLoaded(host.copyWith(hostKeyType: () => null, hostKeyFingerprint: () => null));
  }
}

final hostsProvider = NotifierProvider<HostsController, HostsState>(HostsController.new);

// ── Active host ──────────────────────────────────────────────────────────────

/// Whether a cold start restores the last host. Manual connects and their
/// short-network-outage recovery are independent of this preference.
class RemoteAutoConnectController extends Notifier<bool> {
  static const prefsKey = 'remote_auto_connect_on_startup';
  late Future<void> _loaded;

  @override
  bool build() {
    _loaded = _load();
    return true;
  }

  Future<void> _load() async {
    try {
      final stored = (await SharedPreferences.getInstance()).getBool(prefsKey);
      if (stored != null && ref.mounted) state = stored;
    } catch (_) {}
  }

  Future<void> set(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    state = value;
    try {
      await (await SharedPreferences.getInstance()).setBool(prefsKey, value);
    } catch (_) {}
  }
}

final remoteAutoConnectProvider = NotifierProvider<RemoteAutoConnectController, bool>(RemoteAutoConnectController.new);

/// Which host the chat, session list and new chats use. Persisted.
class ActiveHostController extends Notifier<HostRef> {
  static const prefsKey = 'active_host';
  bool _touched = false;
  late Future<void> _loaded;

  @override
  HostRef build() {
    // Read the startup preference now, so the remote hosts page shows the
    // stored value from its first frame.
    ref.read(remoteAutoConnectProvider);
    _loaded = _restore();
    return HostRef.local;
  }

  /// The startup host choice has settled, including a disabled auto-connect
  /// preference or an earlier explicit selection.
  Future<void> get ready => _loaded;

  Future<void> _restore() async {
    final owner = ref;
    try {
      final prefs = await SharedPreferences.getInstance();
      final restored = HostRef.decode(prefs.getString(prefsKey));
      final autoConnect = prefs.getBool(RemoteAutoConnectController.prefsKey) ?? true;
      if (!_touched && owner.mounted && autoConnect && restored.kind != HostKind.relay) state = restored;
    } catch (_) {
      // No preferences backend (tests): stay on 本机.
    }
  }

  /// Switches hosts. The open conversation belongs to the old host, so the
  /// chat goes back to "新对话".
  void select(HostRef host) {
    if (host.kind == HostKind.relay) return;
    _touched = true;
    if (host == state && host.name == state.name) return;
    final changed = host != state;
    state = host;
    if (changed) ref.read(currentSessionProvider.notifier).select(null);
    unawaited(
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(prefsKey, host.encode()))
          .catchError((_) => false),
    );
  }

  /// Hosts matching [gone] no longer exist: leave one in use for 本机, and
  /// drop one only saved for
  /// the next launch (with 连接上次使用的主机 off, this launch never used it).
  Future<void> forget(bool Function(HostRef host) gone) async {
    if (gone(state)) {
      select(HostRef.local);
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (gone(HostRef.decode(prefs.getString(prefsKey)))) await prefs.setString(prefsKey, HostRef.local.encode());
    } catch (_) {}
  }
}

final activeHostProvider = NotifierProvider<ActiveHostController, HostRef>(ActiveHostController.new);
