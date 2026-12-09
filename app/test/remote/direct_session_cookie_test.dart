import 'dart:async';

import 'package:dsh_app/remote/direct/direct_link.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dsh_app/state/connection_state.dart';

const _url = 'https://host.example/dsh';
const _config = DirectHostConfig(id: 'direct-cookie', name: 'Server', baseUri: _url);
const _configWithBasicAuth = DirectHostConfig(
  id: 'direct-cookie-basic',
  name: 'Server',
  baseUri: _url,
  basicAuthUser: 'owner',
);
const _portedUrl = 'http://100.116.80.16:3080';
final _portedConfig = DirectHostConfig(id: 'direct-cookie-port', name: 'Server', baseUri: _portedUrl);

/// One connector call, as the link made it.
typedef _Call = ({String? token, DshCookie? cookie});

DshCookie _cookie({String authority = 'host.example', String value = 'v1.payload.signature', DateTime? expiresAt}) =>
    DshCookie(
      name: 'dsh-auth-test',
      value: value,
      authority: authority,
      expiresAt: expiresAt ?? DateTime.now().add(const Duration(days: 1)),
    );

DshClient _client({DshCookie? cookie}) => DshClient(DshConnection(Uri.parse(_url), cookie: cookie));

/// A connector that records every call and answers from [respond].
DirectClientConnector _fake(List<_Call> calls, DshClient Function(String? token, DshCookie? cookie) respond) =>
    ({required baseUri, token, cookie, basicAuth}) async {
      calls.add((token: token, cookie: cookie));
      return respond(token, cookie);
    };

DirectHostLink _link({
  DirectHostConfig config = _config,
  required DirectSecrets secrets,
  required DirectClientConnector connectClient,
  List<DshCookie>? saved,
  DirectTokenRefresher? refreshToken,
}) => DirectHostLink(
  config: config,
  loadSecrets: () async => secrets,
  refreshToken: refreshToken,
  saveSessionCookie: saved == null
      ? null
      : (cookie) async {
          saved.add(cookie);
        },
  connectClient: connectClient,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('provider saves a cookie minted after renaming during token login', () async {
    final minted = _cookie();
    late final ProviderContainer c;
    c = ProviderContainer(overrides: [
      secretStoreProvider.overrideWithValue(MemorySecretStore()),
      networkKicksProvider.overrideWithValue(const Stream.empty()),
      directClientConnectorProvider.overrideWithValue(({required baseUri, token, cookie, basicAuth}) async {
        expect(token, 'launch-token');
        await c.read(hostsProvider.notifier).saveDirect(_config.copyWith(name: 'Renamed'));
        return _client(cookie: minted);
      }),
    ]);
    addTearDown(c.dispose);
    final hosts = c.read(hostsProvider.notifier);
    await hosts.ready;
    await hosts.saveDirect(_config, secrets: const DirectSecrets(token: 'launch-token'));
    final sub = c.listen(hostLinkProvider(const HostRef.direct('direct-cookie')), (_, _) {});
    addTearDown(sub.close);
    final link = sub.read()!;
    await link.open();
    expect(sub.read(), same(link));
    expect((link as DirectHostLink).config.name, 'Renamed');
    expect((await hosts.loadDirectSecrets(_config.id)).sessionCookie?.value, minted.value);
  });

  test('rejects a cookie from a Direct link after identity change', () async {
    final entered = Completer<void>(), release = Completer<DshClient>();
    final c = ProviderContainer(overrides: [
      secretStoreProvider.overrideWithValue(MemorySecretStore()),
      networkKicksProvider.overrideWithValue(const Stream.empty()),
      directClientConnectorProvider.overrideWithValue(({required baseUri, token, cookie, basicAuth}) async {
        entered.complete();
        return release.future;
      }),
    ]);
    addTearDown(c.dispose);
    final hosts = c.read(hostsProvider.notifier);
    await hosts.ready;
    await hosts.saveDirect(_config, secrets: const DirectSecrets(token: 'launch-token'));
    final sub = c.listen(hostLinkProvider(const HostRef.direct('direct-cookie')), (_, _) {});
    addTearDown(sub.close);
    final opening = sub.read()!.open();
    await entered.future;
    await hosts.saveDirect(_config.copyWith(baseUri: 'https://new.example/dsh'));
    release.complete(_client(cookie: _cookie(value: 'v1.old-link.payload')));
    await expectLater(opening, throwsA(isA<StateError>()));
    expect((await hosts.loadDirectSecrets(_config.id)).sessionCookie, isNull);
  });

  group('session cookie preferred', () {
    test('uses the stored cookie and never sends the token', () async {
      final stored = _cookie();
      final calls = <_Call>[];
      final saved = <DshCookie>[];
      final link = _link(
        secrets: DirectSecrets(token: 'launch-token', sessionCookie: stored),
        connectClient: _fake(calls, (_, _) => _client()),
        saved: saved,
      );
      addTearDown(link.close);
      await link.open();
      expect(calls, hasLength(1));
      expect(calls.single.token, isNull);
      expect(calls.single.cookie, stored);
      expect(saved, isEmpty);
      expect(link.status.isConnected, isTrue);
    });

    test('a cookie bound to host:port is sent', () async {
      final stored = _cookie(authority: '100.116.80.16:3080');
      final calls = <_Call>[];
      final link = _link(
        config: _portedConfig,
        secrets: DirectSecrets(token: 'launch-token', sessionCookie: stored),
        connectClient: _fake(calls, (_, _) => _client()),
      );
      addTearDown(link.close);
      await link.open();
      expect(calls, hasLength(1));
      expect(calls.single.cookie, stored);
      expect(link.status.isConnected, isTrue);
    });

    test('a rejected cookie falls back to the token and saves the minted cookie', () async {
      final stored = _cookie();
      final minted = _cookie(value: 'v1.fresh.payload', expiresAt: DateTime.now().add(const Duration(days: 30)));
      final calls = <_Call>[];
      final saved = <DshCookie>[];
      final link = _link(
        secrets: DirectSecrets(token: 'launch-token', sessionCookie: stored),
        connectClient: _fake(calls, (token, cookie) {
          if (cookie != null) throw const DshHttpException(401, 'rejected');
          return _client(cookie: minted);
        }),
        saved: saved,
      );
      addTearDown(link.close);
      await link.open();
      expect(calls, hasLength(2));
      expect(calls[0].token, isNull);
      expect(calls[0].cookie, stored);
      expect(calls[1].token, 'launch-token');
      expect(calls[1].cookie, isNull);
      expect(saved, hasLength(1));
      expect(saved.single.value, minted.value);
      expect(saved.single.authority, minted.authority);
      expect(link.status.isConnected, isTrue);
      expect(link.islandTarget, (_url, 'launch-token'));
    });

    test('an expired cookie is never sent', () async {
      final stored = _cookie(expiresAt: DateTime.now().subtract(const Duration(days: 1)));
      final calls = <_Call>[];
      final saved = <DshCookie>[];
      final link = _link(
        secrets: DirectSecrets(token: 'launch-token', sessionCookie: stored),
        connectClient: _fake(calls, (_, _) => _client()),
        saved: saved,
      );
      addTearDown(link.close);
      await link.open();
      expect(calls, hasLength(1));
      expect(calls.single.token, 'launch-token');
      expect(calls.single.cookie, isNull);
      expect(saved, isEmpty);
    });

    test('a cookie for another authority is never sent', () async {
      final stored = _cookie(authority: 'other.example');
      final calls = <_Call>[];
      final link = _link(
        secrets: DirectSecrets(token: 'launch-token', sessionCookie: stored),
        connectClient: _fake(calls, (_, _) => _client()),
      );
      addTearDown(link.close);
      await link.open();
      expect(calls, hasLength(1));
      expect(calls.single.token, 'launch-token');
      expect(calls.single.cookie, isNull);
    });

    test('a token login saves the minted cookie', () async {
      final minted = _cookie(value: 'v1.fresh.payload', expiresAt: DateTime.now().add(const Duration(days: 30)));
      final calls = <_Call>[];
      final saved = <DshCookie>[];
      final link = _link(
        secrets: const DirectSecrets(token: 'launch-token'),
        connectClient: _fake(calls, (_, _) => _client(cookie: minted)),
        saved: saved,
      );
      addTearDown(link.close);
      await link.open();
      expect(calls, hasLength(1));
      expect(calls.single.token, 'launch-token');
      expect(calls.single.cookie, isNull);
      expect(saved, hasLength(1));
      expect(saved.single.value, minted.value);
    });

    test('no minted cookie means nothing to save', () async {
      final calls = <_Call>[];
      final saved = <DshCookie>[];
      final link = _link(
        secrets: const DirectSecrets(token: 'launch-token'),
        connectClient: _fake(calls, (_, _) => _client()),
        saved: saved,
      );
      addTearDown(link.close);
      await link.open();
      expect(saved, isEmpty);
    });

    test('a rejected cookie then a rejected token still refreshes once', () async {
      final stored = _cookie();
      final minted = _cookie(value: 'v1.fresh.payload', expiresAt: DateTime.now().add(const Duration(days: 30)));
      final calls = <_Call>[];
      final saved = <DshCookie>[];
      final link = _link(
        secrets: DirectSecrets(token: 'old-token', sessionCookie: stored),
        connectClient: _fake(calls, (token, cookie) {
          if (cookie != null) throw const DshHttpException(401, 'rejected');
          if (token == 'old-token') throw const DshHttpException(401, 'rejected');
          return _client(cookie: minted);
        }),
        saved: saved,
        refreshToken: (_) async => 'new-token',
      );
      addTearDown(link.close);
      await link.open();
      expect(calls, hasLength(3));
      expect(calls[0].cookie, stored);
      expect(calls[1].token, 'old-token');
      expect(calls[2].token, 'new-token');
      expect(saved, hasLength(1));
      expect(saved.single.value, minted.value);
      expect(link.islandTarget, (_url, 'new-token'));
    });
  });

  group('session cookie storage', () {
    late MemorySecretStore store;
    late ProviderContainer container;

    setUp(() async {
      store = MemorySecretStore();
      container = ProviderContainer(overrides: [secretStoreProvider.overrideWithValue(store)]);
      await container.read(hostsProvider.notifier).ready;
    });
    tearDown(() => container.dispose());

    test('saveDirect round-trips the cookie', () async {
      final cookie = _cookie(expiresAt: DateTime.utc(2027, 1, 1));
      await container
          .read(hostsProvider.notifier)
          .saveDirect(
            _config,
            secrets: DirectSecrets(token: 'launch-token', sessionCookie: cookie),
          );
      final loaded = await container.read(hostsProvider.notifier).loadDirectSecrets(_config.id);
      expect(loaded.token, 'launch-token');
      expect(loaded.sessionCookie?.name, cookie.name);
      expect(loaded.sessionCookie?.value, cookie.value);
      expect(loaded.sessionCookie?.authority, cookie.authority);
      expect(loaded.sessionCookie?.expiresAt?.millisecondsSinceEpoch, cookie.expiresAt?.millisecondsSinceEpoch);
    });

    test('a save without a cookie leaves a stored cookie alone', () async {
      final cookie = _cookie();
      await container
          .read(hostsProvider.notifier)
          .saveDirect(
            _config,
            secrets: DirectSecrets(token: 'launch-token', sessionCookie: cookie),
          );
      await container
          .read(hostsProvider.notifier)
          .saveDirect(_config, secrets: const DirectSecrets(token: 'other-token'));
      final loaded = await container.read(hostsProvider.notifier).loadDirectSecrets(_config.id);
      expect(loaded.token, 'other-token');
      expect(loaded.sessionCookie?.value, cookie.value);
    });

    test('removeDirect deletes the cookie', () async {
      await container
          .read(hostsProvider.notifier)
          .saveDirect(
            _config,
            secrets: DirectSecrets(token: 'launch-token', sessionCookie: _cookie()),
          );
      await container.read(hostsProvider.notifier).removeDirect(_config.id);
      expect(store.values.containsKey(DirectSecrets.sessionCookieKey(_config.id)), isFalse);
      final loaded = await container.read(hostsProvider.notifier).loadDirectSecrets(_config.id);
      expect(loaded.token, isNull);
      expect(loaded.sessionCookie, isNull);
    });

    test('updateDirectSessionCookie replaces only the cookie', () async {
      final first = _cookie();
      final second = _cookie(value: 'v1.second.payload');
      await container
          .read(hostsProvider.notifier)
          .saveDirect(
            _configWithBasicAuth,
            secrets: DirectSecrets(token: 'launch-token', basicAuthPassword: 'password', sessionCookie: first),
          );
      expect(
        await container.read(hostsProvider.notifier).updateDirectSessionCookie(_configWithBasicAuth.id, second),
        isTrue,
      );
      final loaded = await container.read(hostsProvider.notifier).loadDirectSecrets(_configWithBasicAuth.id);
      expect(loaded.token, 'launch-token');
      expect(loaded.basicAuthPassword, 'password');
      expect(loaded.sessionCookie?.value, second.value);
      expect(await container.read(hostsProvider.notifier).updateDirectSessionCookie('direct-missing', second), isFalse);
    });

    test('a malformed stored cookie loads as absent', () async {
      await store.write(DirectSecrets.sessionCookieKey(_config.id), 'not-json');
      expect((await container.read(hostsProvider.notifier).loadDirectSecrets(_config.id)).sessionCookie, isNull);
      await store.write(
        DirectSecrets.sessionCookieKey(_config.id),
        '{"name":"other","value":"x","authority":"host.example"}',
      );
      expect((await container.read(hostsProvider.notifier).loadDirectSecrets(_config.id)).sessionCookie, isNull);
      await store.write(DirectSecrets.sessionCookieKey(_config.id), DirectSecrets.encodeSessionCookie(_cookie()));
      expect((await container.read(hostsProvider.notifier).loadDirectSecrets(_config.id)).sessionCookie, isNotNull);
    });
  });
}
