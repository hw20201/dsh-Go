import 'dart:convert';

import 'package:dsh_app/pets/pet_overlay_actions.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_ssh.dart';

const _direct = DirectHostConfig(
  id: 'direct-existing',
  name: 'Existing server',
  baseUri: 'https://host.example/dsh',
  basicAuthUser: 'owner',
  relayHostId: 'old-remote-host',
  relayServerUrl: 'https://retired.example',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final withCookie in [false, true]) {
    test('legacy-associated direct host survives restart with cookie=$withCookie', () async {
      final cookie = DshCookie(
        name: 'dsh-auth-fixture',
        value: 'synthetic-cookie',
        authority: 'host.example',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      );
      final directJson = jsonEncode([_direct.toJson()]);
      final sshJson = jsonEncode([sampleSsh.toJson()]);
      SharedPreferences.setMockInitialValues({
        HostsController.directPrefsKey: directJson,
        HostsController.prefsKey: sshJson,
        ActiveHostController.prefsKey: const HostRef.direct('direct-existing').encode(),
        'remote_relay_server': 'https://retired.example',
        'remote_transport_policy': 'relayOnly',
      });
      final secrets = MemorySecretStore();
      secrets.values.addAll({
        DirectSecrets.tokenKey(_direct.id): 'synthetic-token',
        DirectSecrets.basicAuthPasswordKey(_direct.id): 'synthetic-basic-password',
        if (withCookie) DirectSecrets.sessionCookieKey(_direct.id): DirectSecrets.encodeSessionCookie(cookie),
        SshSecrets.passwordKey(sampleSsh.id): 'synthetic-ssh-password',
      });
      final before = Map<String, String>.of(secrets.values);
      var connects = 0;
      final container = ProviderContainer(overrides: [
        secretStoreProvider.overrideWithValue(secrets),
        networkKicksProvider.overrideWithValue(const Stream.empty()),
        directClientConnectorProvider.overrideWithValue(({required baseUri, token, cookie, basicAuth}) async {
          connects++;
          expect(baseUri, _direct.uri);
          expect(basicAuth?.username, 'owner');
          expect(basicAuth?.password, 'synthetic-basic-password');
          expect(token, withCookie ? isNull : 'synthetic-token');
          expect(cookie?.value, withCookie ? 'synthetic-cookie' : isNull);
          return DshClient(DshConnection(baseUri));
        }),
      ]);
      addTearDown(container.dispose);
      await container.read(hostsProvider.notifier).ready;
      await container.read(activeHostProvider.notifier).ready;
      const selected = HostRef.direct('direct-existing');
      expect(container.read(activeHostProvider), selected);
      final saved = container.read(hostsProvider).direct.single;
      expect(saved.relayHostId, _direct.relayHostId);
      expect(saved.relayServerUrl, _direct.relayServerUrl);
      expect(container.read(hostsProvider).ssh.single, sampleSsh);
      final subscription = container.listen(hostLinkProvider(selected), (_, _) {});
      addTearDown(subscription.close);
      await subscription.read()!.open();
      expect(subscription.read()!.status.isConnected, isTrue);
      expect(connects, 1);
      expect(container.read(hostLinkProvider(const HostRef.relay('old-remote-host'))), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(HostsController.directPrefsKey), directJson);
      expect(prefs.getString(HostsController.prefsKey), sshJson);
      expect(secrets.values, before);
    });
  }

  test('old relay selection never activates a transport or clears direct and SSH hosts', () async {
    final directJson = jsonEncode([_direct.toJson()]);
    final sshJson = jsonEncode([sampleSsh.toJson()]);
    const legacy = HostRef.relay('old-remote-host');
    SharedPreferences.setMockInitialValues({
      HostsController.directPrefsKey: directJson,
      HostsController.prefsKey: sshJson,
      ActiveHostController.prefsKey: legacy.encode(),
    });
    final secrets = MemorySecretStore();
    secrets.values[DirectSecrets.tokenKey(_direct.id)] = 'synthetic-token';
    final container = ProviderContainer(overrides: [secretStoreProvider.overrideWithValue(secrets)]);
    addTearDown(container.dispose);
    await container.read(hostsProvider.notifier).ready;
    await container.read(activeHostProvider.notifier).ready;
    expect(container.read(activeHostProvider), HostRef.local);
    expect(container.read(hostLinkProvider(legacy)), isNull);
    container.read(activeHostProvider.notifier).select(const HostRef.direct('direct-existing'));
    container.read(activeHostProvider.notifier).select(legacy);
    expect(container.read(activeHostProvider), const HostRef.direct('direct-existing'));
    expect(container.read(hostsProvider).direct.single.id, _direct.id);
    expect(container.read(hostsProvider).ssh.single, sampleSsh);
    expect(secrets.values[DirectSecrets.tokenKey(_direct.id)], 'synthetic-token');
  });

  test('pet actions target saved direct hosts and retain trusted SSH choices', () async {
    SharedPreferences.setMockInitialValues({
      HostsController.directPrefsKey: jsonEncode([_direct.toJson()]),
      HostsController.prefsKey: jsonEncode([sampleSsh.toJson()]),
    });
    final container = ProviderContainer(overrides: [secretStoreProvider.overrideWithValue(MemorySecretStore())]);
    addTearDown(container.dispose);
    await container.read(hostsProvider.notifier).ready;
    expect(petActionHost(const HostRef.direct('direct-existing').encode()), const HostRef.direct('direct-existing'));
    expect(petActionHost(const HostRef.relay('old-remote-host').encode()), isNull);
    final choices = container.read(petHostChoicesProvider).map((choice) => choice.host).toList();
    expect(choices, contains(const HostRef.direct('direct-existing')));
    expect(choices, contains(HostRef.ssh(sampleSsh.id)));
    expect(choices.where((host) => host.kind == HostKind.relay), isEmpty);
  });
}
