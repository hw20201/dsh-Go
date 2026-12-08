import 'dart:async';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/network_details_sheet.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';

const _host = HostRef.direct('direct-server');

class _InspectableLink extends HostLink implements NetworkInspectableHostLink {
  _InspectableLink(this._status);

  HostLinkStatus _status;
  VoidCallback? onStatusSample;

  @override
  HostLinkStatus get status {
    final snapshot = _status;
    final onSample = onStatusSample;
    onStatusSample = null;
    onSample?.call();
    return snapshot;
  }

  final changes = StreamController<HostLinkStatus>.broadcast(sync: true);
  int inspections = 0;
  int closes = 0;
  int opens = 0;
  Future<RemoteNetworkStatus?> Function()? inspect;

  void emit(HostLinkStatus next) {
    _status = next;
    changes.add(next);
  }

  @override
  Future<RemoteNetworkStatus?> inspectNetwork() async {
    inspections++;
    final result = await inspect?.call();
    if (result != null && status.isConnected) {
      emit(HostLinkStatus(HostLinkPhase.connected, path: result.path, network: result));
    }
    return result;
  }

  @override
  Stream<HostLinkStatus> get statuses => changes.stream;
  @override
  DshClient? get currentClient => null;
  @override
  Stream<DshClient> get clients => const Stream.empty();
  @override
  Future<DshClient> open() {
    opens++;
    throw UnimplementedError();
  }
  @override
  void kick() {}
  @override
  void retry() {}
  @override
  Future<void> close() async {
    closes++;
  }
}

void main() {
  test('host status cannot miss a ready transition during the first snapshot', () async {
    const host = HostRef.direct('direct-server');
    final link = _InspectableLink(const HostLinkStatus(HostLinkPhase.connecting, step: HostLinkStep.connect));
    final container = ProviderContainer(overrides: [hostLinkProvider.overrideWith((ref, _) => link)]);
    addTearDown(container.dispose);
    final phases = <HostLinkPhase>[];
    final sub = container.listen(hostLinkStatusProvider(host), (_, next) {
      final phase = next.value?.phase;
      if (phase == null) return;
      phases.add(phase);
      if (phase == HostLinkPhase.connecting) link.emit(const HostLinkStatus(HostLinkPhase.connected));
    }, fireImmediately: true);
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(phases, contains(HostLinkPhase.connected));
    expect(container.read(hostLinkStatusProvider(host)).value?.isConnected, isTrue);
  });

  setUp(() {
    AppLocale.use(AppLocale.zhCN);
    SharedPreferences.setMockInitialValues({ActiveHostController.prefsKey: _host.encode()});
  });

  test('the host link subscription sees a broadcast scheduled during the initial snapshot', () async {
    final link = _InspectableLink(const HostLinkStatus(HostLinkPhase.connecting));
    addTearDown(link.changes.close);
    bool? listeningWhenSampled;
    link.onStatusSample = () {
      // A fast handshake completes before the old async* resumes after its first yield.
      listeningWhenSampled = link.changes.hasListener;
      scheduleMicrotask(() => link.emit(const HostLinkStatus(HostLinkPhase.connected)));
    };
    final container = ProviderContainer(overrides: [hostLinkProvider.overrideWith((ref, host) => link)]);
    addTearDown(container.dispose);
    final provider = hostLinkStatusProvider(_host);
    final phases = <HostLinkPhase>[];
    container.listen(provider, (_, next) {
      if (next.value case final status?) phases.add(status.phase);
    }, fireImmediately: true);
    await Future<void>.delayed(Duration.zero);
    expect(listeningWhenSampled, isTrue);
    expect(phases, [HostLinkPhase.connecting, HostLinkPhase.connected]);

    link.emit(const HostLinkStatus(HostLinkPhase.reconnecting));
    link.emit(const HostLinkStatus(HostLinkPhase.connected));
    await Future<void>.delayed(Duration.zero);
    expect(phases, [
      HostLinkPhase.connecting,
      HostLinkPhase.connected,
      HostLinkPhase.reconnecting,
      HostLinkPhase.connected,
    ]);
  });

  for (final host in [const HostRef.direct('direct-server'), const HostRef.ssh('ssh-server')]) {
    testWidgets('${host.kind.name} details observe status without opening or probing', (tester) async {
      final link = _InspectableLink(const HostLinkStatus(HostLinkPhase.connected));
      addTearDown(link.changes.close);
      usePhoneSurface(tester);
      await tester.pumpWidget(goldenApp(
        home: Scaffold(body: RemoteNetworkDetailsSheet(host: host)),
        brightness: Brightness.light,
        overrides: [
          hostLinkProvider.overrideWith((ref, _) => link),
          hostNameProvider.overrideWith((ref, _) => 'Workstation'),
        ],
      ));
      await tester.pump();
      expect(find.text('Workstation'), findsOneWidget);
      expect(find.text(host.kind == HostKind.ssh ? 'SSH' : appL10n.stateDirect), findsOneWidget);
      expect(find.text(appL10n.remoteConnected), findsOneWidget);
      expect(find.text('DSH Remote'), findsNothing);
      expect(link.inspections, 0);
      expect(link.opens, 0);
      link.emit(const HostLinkStatus(HostLinkPhase.reconnecting));
      await tester.pumpAndSettle();
      expect(find.text(appL10n.remoteReconnecting), findsOneWidget);
      expect(link.inspections, 0);
      expect(link.opens, 0);
    });
  }
}
