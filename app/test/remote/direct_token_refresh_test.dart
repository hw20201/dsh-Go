import 'dart:async';

import 'package:dsh_app/remote/direct/direct_link.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';


const _url = 'https://host.example/dsh';
const _direct = DirectHostConfig(
  id: 'direct-sync',
  name: 'Server',
  baseUri: _url,
  basicAuthUser: 'owner',
  relayHostId: 'mac',
  relayServerUrl: 'https://dsh.r2049.cn',
);

DshClient _client() => DshClient(DshConnection(Uri.parse(_url)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('direct login', () {
    test('401 fetches once, retries direct with new token and preserves Basic Auth', () async {
      final attempts = <String>[];
      final passwords = <String?>[];
      var refreshes = 0;
      final link = DirectHostLink(
        config: _direct,
        loadSecrets: () async => const DirectSecrets(token: 'old-token', basicAuthPassword: 'password'),
        refreshToken: (rejected) async {
          expect(rejected, 'old-token');
          refreshes++;
          return 'new-token';
        },
        connectClient: ({required baseUri, token, cookie, basicAuth}) async {
          attempts.add(token!);
          passwords.add(basicAuth?.password);
          if (token == 'old-token') throw const DshHttpException(401, 'rejected');
          return _client();
        },
      );
      addTearDown(link.close);
      await Future.wait([link.open(), link.open()]);
      expect(attempts, ['old-token', 'new-token']);
      expect(passwords, ['password', 'password']);
      expect(refreshes, 1);
      expect(link.status.isConnected, isTrue);
      expect(link.islandTarget, (_url, 'new-token'));
    });

    for (final refreshed in <String?>[null, '', 'old-token', 'new-token']) {
      test('failed refresh $refreshed never loops or publishes rejected credentials', () async {
        var attempts = 0;
        var refreshes = 0;
        final link = DirectHostLink(
          config: _direct,
          loadSecrets: () async => const DirectSecrets(token: 'old-token'),
          refreshToken: (_) async {
            refreshes++;
            return refreshed;
          },
          connectClient: ({required baseUri, token, cookie, basicAuth}) async {
            attempts++;
            throw const DshHttpException(401, 'rejected');
          },
        );
        addTearDown(link.close);
        await expectLater(link.open(), throwsA(isA<HostLinkError>().having((e) => e.retryable, 'retryable', false)));
        expect(attempts, refreshed == 'new-token' ? 2 : 1);
        expect(refreshes, 1);
        expect(link.islandTarget, isNull);
      });
    }

    test('403 does not request credentials', () async {
      var refreshes = 0;
      final link = DirectHostLink(
        config: _direct,
        loadSecrets: () async => const DirectSecrets(token: 'old-token'),
        refreshToken: (_) async {
          refreshes++;
          return 'new-token';
        },
        connectClient: ({required baseUri, token, cookie, basicAuth}) async =>
            throw const DshHttpException(403, 'denied'),
      );
      addTearDown(link.close);
      await expectLater(link.open(), throwsA(isA<HostLinkError>()));
      expect(refreshes, 0);
    });

    test('retryable Remote errors do not start another credential refresh', () async {
      var refreshes = 0;
      final link = DirectHostLink(
        config: _direct,
        loadSecrets: () async => const DirectSecrets(token: 'old-token'),
        refreshToken: (_) async {
          refreshes++;
          throw const HostLinkError(HostLinkErrorKind.unreachable, 'offline', retryable: true);
        },
        connectClient: ({required baseUri, token, cookie, basicAuth}) async =>
            throw const DshHttpException(401, 'rejected'),
      );
      addTearDown(link.close);
      await expectLater(link.open(), throwsA(isA<HostLinkError>().having((e) => e.retryable, 'retryable', false)));
      expect(refreshes, 1);
    });

    test('closing while refreshing prevents a late retry', () async {
      final refreshing = Completer<void>();
      final token = Completer<String?>();
      var attempts = 0;
      final link = DirectHostLink(
        config: _direct,
        loadSecrets: () async => const DirectSecrets(token: 'old-token'),
        refreshToken: (_) {
          refreshing.complete();
          return token.future;
        },
        connectClient: ({required baseUri, token, cookie, basicAuth}) async {
          attempts++;
          throw const DshHttpException(401, 'rejected');
        },
      );
      final opening = link.open();
      final expectation = expectLater(opening, throwsA(isA<StateError>()));
      await refreshing.future;
      await link.close();
      token.complete('new-token');
      await expectation;
      expect(attempts, 1);
    });
  });

  test('legacy associations remain metadata on an independent direct host', () {
    final scoped = DirectHostConfig.fromJson(_direct.toJson())!;
    expect(scoped.relayServerUrl, 'https://dsh.r2049.cn');
    expect(scoped.relayHostId, 'mac');
    expect(scoped.uri, Uri.parse(_url));
    expect(scoped.toJson().containsKey('token'), isFalse);
  });
}
