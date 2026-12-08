import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/runtime/android_background_turns.dart';
import 'package:dsh_app/runtime/background_protection.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';


class _Client extends DshClient {
  _Client(this.source) : super.withCarrier(source.carrier);
  final DshClient source;
  final snapshots = <Completer<List<SessionSummary>>>[];

  @override
  DshMux get mux => source.mux;

  @override
  Future<List<SessionSummary>> listSessions() {
    final read = Completer<List<SessionSummary>>();
    snapshots.add(read);
    return read.future;
  }
}

class _Local extends LocalConnectionController {
  _Local(this.client);
  final DshClient client;

  @override
  Future<HostConnection?> build() async => HostConnection(client: client, isLocal: true);
}

class _Selected extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;

  @override
  void select(HostRef host) => state = host;
}

class _Bridge extends RuntimeBridge {
  final signals = <bool>[];

  @override
  Future<void> setTurnRunning(bool running) async => signals.add(running);
}

List<SessionSummary> _running(String id) => [
  SessionSummary.fromJson({'sessionId': id, 'running': true}),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding answers every HttpClient request with 400; the loopback host below is real.
  HttpOverrides.global = null;
  test('keeps only current local work, never restoring a finished turn from a late snapshot', () async {
    final host = await _MuxTestHost.start();
    addTearDown(host.close);
    final client = _Client(await host.connect());
    final bridge = _Bridge();
    final container = ProviderContainer(
      overrides: [
        operatingSystemProvider.overrideWithValue('android'),
        activeHostProvider.overrideWith(_Selected.new),
        localConnectionProvider.overrideWith(() => _Local(client)),
        runtimeBridgeProvider.overrideWithValue(bridge),
        backgroundProtectionProvider.overrideWith(
          (ref) => const BackgroundProtection(supported: true, audioEnabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(androidBackgroundTurnsProvider, (_, _) {});
    await container.read(backgroundProtectionProvider.future);
    await container.read(localConnectionProvider.future);
    await container.pump();
    expect(client.snapshots, hasLength(1));

    await host.proof(client, session: 'first', running: true);
    await host.proof(client, session: 'second', running: true);
    await host.proof(client, session: 'first');
    expect(bridge.signals, [true]);
    await host.proof(client, session: 'second');
    expect(bridge.signals, [true, false]);
    client.snapshots[0].complete(_running('first'));
    await container.pump();
    expect(bridge.signals, [true, false]);

    await host.proof(client, running: true);
    final selected = container.read(activeHostProvider.notifier);
    selected.select(const HostRef.ssh('remote'));
    await container.pump();
    expect(bridge.signals, [true, false, true, false]);
    await host.proof(client, running: true);
    expect(bridge.signals, [true, false, true, false]);

    selected.select(HostRef.local);
    await container.pump();
    expect(client.snapshots, hasLength(2));
    await host.proof(client, running: true);
    await client.mux.close();
    client.snapshots[1].complete(_running('task'));
    await container.pump();
    expect(bridge.signals, [true, false, true, false, true, false]);
  });
}

/// Session status receipts only: no optional companion or phone API is required.
class _MuxTestHost {
  _MuxTestHost._(this.server) { server.listen(_handle); }
  static Future<_MuxTestHost> start() async =>
      _MuxTestHost._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
  final HttpServer server;
  final sockets = <WebSocket>[];
  final clients = <DshClient>[];
  final eventIds = <WebSocket, String>{};

  Future<DshClient> connect() async {
    final client = await DshClient.connect(
      baseUri: Uri.parse('http://127.0.0.1:${server.port}'), token: 'test',
      muxOptions: const MuxOptions(autoReconnect: false),
    );
    clients.add(client);
    return client;
  }

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/' && request.uri.queryParameters['token'] == 'test') {
      request.response..statusCode = 303
        ..headers.set('location', './')
        ..headers.add('set-cookie', 'dsh-auth-work=v1.test; Path=/; HttpOnly');
      await request.response.close();
      return;
    }
    if (request.headers.value('cookie') != 'dsh-auth-work=v1.test') {
      request.response.statusCode = 401;
      await request.response.close();
      return;
    }
    if (request.uri.path == '/api/remote.mux') {
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.listen((raw) {
        final frame = jsonDecode(raw as String) as Map;
        if (frame['type'] == 'open' && frame['endpoint'] == r'$events') {
          eventIds[socket] = frame['streamId'] as String;
          _event(socket, {'type': 'ready', 'clientId': 'client-${sockets.length}',
            'host': {'home': '/test'}});
        }
      });
      return;
    }
    request.response.statusCode = 404;
    await request.response.close();
  }

  void _event(WebSocket socket, Map<String, Object?> value) =>
      socket.add(jsonEncode({'type': 'item', 'streamId': eventIds[socket], 'value': value}));

  Future<void> proof(DshClient client, {String session = 'task', bool running = false}) async {
    final received = client.mux.hostEventReceipts.firstWhere((r) => r.event is SessionStatusEvent);
    _event(sockets.last, {'type': 'emit', 'event': 'api-session/status', 'args': [session, running]});
    await received;
  }

  Future<void> close() async {
    for (final client in clients) { await client.close(); }
    for (final socket in sockets) { await socket.close(); }
    await server.close(force: true);
  }
}
