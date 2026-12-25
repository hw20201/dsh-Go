import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/direct/direct_link.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/media_generation.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _a = DirectHostConfig(id: 'a', name: 'A', baseUri: 'https://example.com/dsh/');
const _b = DirectHostConfig(id: 'b', name: 'B', baseUri: 'https://example.com/dvhf/');
const _cookie = DshCookie(name: 'dsh-auth-test', value: 'fixture', authority: 'example.com');

void main() {
  late MemorySecretStore store;

  ProviderContainer launch() {
    final c = ProviderContainer(overrides: [secretStoreProvider.overrideWithValue(store)]);
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    store = MemorySecretStore();
    SharedPreferences.setMockInitialValues({});
  });

  test('a URL or sibling path identifies the mount, never query credentials', () {
    expect(DirectHostConfig.parseAddress('example.com/dsh///'), _a.uri);
    expect(DirectHostConfig.parseAddress('/dvhf/', initialOrigin: _a.origin), _b.uri);
    expect(_a.connectionKey, isNot(_b.connectionKey));
    expect(_a.copyWith(baseUri: 'https://example.com/dsh').connectionKey, _a.connectionKey);
    expect(_a.displayAddress, 'https://example.com/dsh/');
    for (final bad in ['//other.test/', 'https://name:pw@example.com/', 'example.com/dsh/?token=x', 'example.com/#x']) {
      expect(DirectHostConfig.parseAddress(bad, initialOrigin: _a.origin), isNull);
    }
    final legacy = _a.copyWith(baseUri: 'https://name:pw@example.com/dsh/?token=x');
    expect(legacy.displayAddress, _a.displayAddress);
    expect(legacy.origin, 'https://example.com');
  });

  test('restart and rename keep only the matching workspace drafts; moving the mount starts empty', () async {
    final c = launch();
    final active = c.read(activeHostProvider.notifier);
    await active.ready;
    final hosts = c.read(hostsProvider.notifier);
    await hosts.saveDirect(_a);
    await hosts.saveDirect(_b);
    final store = c.read(draftStoreProvider.notifier);
    store.save('new', 'unassigned', const []);
    for (final config in [_a, _b]) {
      active.select(HostRef.direct(config.id));
      final keys = c.read(chatDraftKeysProvider);
      store.save(keys(null), config.name, const []);
      store.save(keys('same-id'), 'chat ${config.name}', const []);
      c.read(generateModeProvider.notifier).set(keys(null), const GenerateParams());
      c.read(generateModeProvider.notifier).set(keys('same-id'), const GenerateParams());
    }
    await store.flush();
    await pumpEventQueue();
    final raw = (await SharedPreferences.getInstance()).getString(DraftStore.preferenceKey)!;
    expect(raw, isNot(contains(_a.uri.host)));

    final next = launch();
    final restored = next.read(activeHostProvider.notifier);
    await restored.ready;
    next.read(draftStoreProvider);
    next.read(generateModeProvider);
    await pumpEventQueue();
    expect(next.read(activeHostProvider), HostRef.direct(_b.id));
    final drafts = next.read(draftStoreProvider).drafts;
    final modes = next.read(generateModeProvider).byKey;
    for (final config in [_b, _a]) {
      restored.select(HostRef.direct(config.id));
      final keys = next.read(chatDraftKeysProvider);
      expect(drafts[keys(null)]?.text, config.name);
      expect(drafts[keys('same-id')]?.text, 'chat ${config.name}');
      expect(modes[keys(null)], isNull);
      expect(modes[keys('same-id')], isNotNull);
    }
    final saved = next.read(hostsProvider.notifier);
    await saved.saveDirect(_a.copyWith(name: 'renamed'));
    expect(drafts[next.read(chatDraftKeysProvider)(null)]?.text, 'A');
    await saved.saveDirect(_a.copyWith(baseUri: _b.baseUri), secrets: const DirectSecrets());
    final moved = next.read(chatDraftKeysProvider);
    expect(drafts[moved(null)], isNull);
    expect(drafts[moved('same-id')], isNull);
    expect(drafts['new']?.text, 'unassigned');
  });

  test('switching clears the previous chat and startup restores the chosen path', () async {
    final c = launch();
    final active = c.read(activeHostProvider.notifier);
    await active.ready;
    final hosts = c.read(hostsProvider.notifier);
    await hosts.saveDirect(_a);
    await hosts.saveDirect(_b);
    active.select(const HostRef.direct('a'));
    c.read(currentSessionProvider.notifier).select('only-on-a');
    active.select(const HostRef.direct('b'));
    expect(c.read(currentSessionProvider), isNull);
    await pumpEventQueue();
    final next = launch();
    await next.read(activeHostProvider.notifier).ready;
    expect(next.read(activeHostProvider), const HostRef.direct('b'));
    expect(next.read(hostsProvider).direct.map((h) => h.uri), [_a.uri, _b.uri]);
    expect(next.read(currentSessionProvider), isNull);
    await next.read(hostsProvider.notifier).removeDirect('b');
    expect(next.read(activeHostProvider), const HostRef.direct('a'));
    await next.read(hostsProvider.notifier).removeDirect('a');
    expect(next.read(activeConnectionProvider).value, isNull);
    expect(next.exists(localConnectionProvider), isFalse);
  });

  for (final remembered in [HostRef.local, const HostRef.direct('gone')]) {
    test('a legacy or missing $remembered falls back to a saved workspace without adopting its old chat', () async {
      SharedPreferences.setMockInitialValues({
        ActiveHostController.prefsKey: remembered.encode(),
        HostsController.directPrefsKey: jsonEncode([_a.toJson(), _b.toJson()]),
        'last_session_id': 'unbound',
      });
      final c = launch();
      c.read(currentSessionProvider);
      await c.read(activeHostProvider.notifier).ready;
      await pumpEventQueue();
      expect(c.read(activeHostProvider), const HostRef.direct('a'));
      expect(c.read(currentSessionProvider), isNull);
    });
  }

  test('manual startup never connects, and an early manual selection wins', () async {
    SharedPreferences.setMockInitialValues({
      ActiveHostController.prefsKey: const HostRef.direct('a').encode(),
      HostsController.directPrefsKey: jsonEncode([_a.toJson(), _b.toJson()]),
      RemoteAutoConnectController.prefsKey: false,
    });
    final c = launch();
    await c.read(activeHostProvider.notifier).ready;
    expect(c.read(activeConnectionProvider).value, isNull);
    expect(c.exists(localConnectionProvider), isFalse);
    await c.read(remoteAutoConnectProvider.notifier).set(true);
    final next = launch();
    final active = next.read(activeHostProvider.notifier)..select(const HostRef.direct('b'));
    await active.ready;
    expect(next.read(activeHostProvider), const HostRef.direct('b'));
  });

  test('an existing unscoped cookie survives renaming but not moving to another mount', () async {
    final c = launch();
    final hosts = c.read(hostsProvider.notifier);
    const secrets = DirectSecrets(token: 'saved');
    await hosts.saveDirect(_a, secrets: secrets);
    final key = DirectSecrets.sessionCookieKey(_a.id);
    store.values[key] = jsonEncode(_cookie.toJson());
    await hosts.saveDirect(_a.copyWith(name: 'new name'), secrets: secrets);
    expect((await hosts.loadDirectSecrets('a')).sessionCookie?.value, _cookie.value);
    await hosts.updateDirectSessionCookie('a', _cookie);
    final oldWrite = store.values[key]!;
    await hosts.saveDirect(
      _a.copyWith(baseUri: _b.baseUri),
      secrets: const DirectSecrets(token: 'other'),
    );
    expect(store.values, isNot(contains(key)));
    store.values[key] = oldWrite;
    expect((await hosts.loadDirectSecrets('a')).sessionCookie, isNull);
  });

  test('two mounts with the same cookie name use their own login; only 401 spends the token again', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final origin = 'http://127.0.0.1:${server.port}';
    final a = _a.copyWith(baseUri: '$origin/dsh/');
    final b = _b.copyWith(baseUri: '$origin/dvhf/');
    final issued = <String, String>{};
    final requests = <String>[];
    var denied = false;
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      final token = request.uri.queryParameters['token'];
      final header = request.headers.value(HttpHeaders.cookieHeader);
      if (token != null) {
        requests.add('login:$path');
        expect(token, path == '/dsh/' ? 'first' : 'second');
        expect(header, isNull);
        final value = issued[path] = 'test-${requests.length}';
        response.statusCode = HttpStatus.seeOther;
        response.headers.set(HttpHeaders.setCookieHeader, 'dsh-auth-test=$value; Path=/; HttpOnly');
        response.headers.set(HttpHeaders.locationHeader, './');
      } else {
        requests.add('cookie:$path');
        if (denied) {
          response.statusCode = HttpStatus.forbidden;
        } else if (header != 'dsh-auth-test=${issued[path]}') {
          response.statusCode = HttpStatus.unauthorized;
        }
      }
      await response.close();
    });
    final c = launch();
    final hosts = c.read(hostsProvider.notifier);
    await hosts.saveDirect(a, secrets: const DirectSecrets(token: 'first'));
    await hosts.saveDirect(b, secrets: const DirectSecrets(token: 'second'));

    Future<void> connect(DirectHostConfig config) async {
      final source = launch().read(hostsProvider.notifier);
      await source.ready;
      final link = DirectHostLink(
        config: config,
        loadSecrets: () => source.loadDirectSecrets(config.id),
        saveSessionCookie: (cookie) async {
          await source.updateDirectSessionCookie(config.id, cookie);
        },
        retryFirstOpen: false,
      );
      try {
        final client = await link.open();
        expect(link.webLaunchUri!.path, '${config.uri.path}/');
        expect(client.connection.webSocketUri('/api/mux').path, '${config.uri.path}/api/mux');
        expect(client.connection.resolve('/api/session/list').path, '${config.uri.path}/api/session/list');
        final sibling = config.id == 'a' ? b : a;
        expect(client.connection.ownUri('${sibling.displayAddress}api/session/list'), isNull);
      } finally {
        await link.close();
      }
    }

    await connect(a);
    await connect(b);
    await connect(a);
    await connect(b);
    expect(requests, ['login:/dsh/', 'login:/dvhf/', 'cookie:/dsh/', 'cookie:/dvhf/']);
    issued.remove('/dsh/');
    await connect(a);
    expect(requests.skip(4), ['cookie:/dsh/', 'login:/dsh/']);
    denied = true;
    await expectLater(connect(b), throwsA(isA<HostLinkError>()));
    expect(requests.skip(6), ['cookie:/dvhf/']);
    final saved = (await SharedPreferences.getInstance()).getString(HostsController.directPrefsKey)!;
    expect(saved, isNot(contains('dsh-auth-test')));
    expect(saved, isNot(contains('first')));
    final bCookie = (await hosts.loadDirectSecrets('b')).sessionCookie!;
    await hosts.removeDirect('a');
    expect(store.values.keys.where((k) => k.startsWith('direct.a.')), isEmpty);
    expect((await hosts.loadDirectSecrets('b')).sessionCookie?.value, bCookie.value);
  });
}
