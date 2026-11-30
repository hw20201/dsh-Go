import 'dart:async';

import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/network_details_sheet.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';

const _host = HostRef.relay('mac');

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
  Future<DshClient> open() => throw UnimplementedError();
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
    const host = HostRef.relay('mac');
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

  Future<void> frames(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> reveal(WidgetTester tester, Finder target) async {
    await tester.scrollUntilVisible(target, 220, scrollable: find.byType(Scrollable).first);
  }

  Future<void> pump(
    WidgetTester tester,
    _InspectableLink link, {
    bool page = false,
    String? os,
    HostLink Function(Ref, HostRef)? linkFactory,
  }) async {
    usePhoneSurface(tester);
    addTearDown(link.changes.close);
    await tester.pumpWidget(
      goldenApp(
        home: page ? const RemoteScreen() : const Scaffold(body: RemoteNetworkDetailsSheet(host: _host)),
        brightness: Brightness.light,
        overrides: [
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
          networkKicksProvider.overrideWithValue(const Stream.empty()),
          relayBackendProvider.overrideWithValue(FakeRelayBackend(user: sampleRelayUser)),
          hostLinkProvider.overrideWith((ref, host) => linkFactory?.call(ref, host) ?? link),
          hostNameProvider.overrideWith((ref, host) => 'Workstation'),
          if (os != null) operatingSystemProvider.overrideWithValue(os),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
          ),
        ],
      ),
    );
    await frames(tester);
  }

  testWidgets('automatic routing has no direct toggle or stale search setting', (tester) async {
    await pump(tester, _InspectableLink(HostLinkStatus.idle), page: true);
    expect(find.byKey(const ValueKey('remote-direct')), findsNothing);
    expect(SettingsIndex.spot('remote-direct'), isNull);
    expect(SettingsIndex.spot('remote-auto-connect'), isNotNull);
    // Fork: the '其他方式' entry is gone; the switch lives in the 连接设置
    // section on this same page, reached by scrolling to it.
    final startup = find.byKey(const ValueKey('remote-auto-connect'));
    await reveal(tester, startup);
    expect(startup, findsOneWidget);
  });

  testWidgets('route preference changes and persists without reconnecting the current link', (tester) async {
    final link = _InspectableLink(const HostLinkStatus(HostLinkPhase.connected, path: RelayPath.relay));
    await pump(tester, link, page: true);
    // The route section sits below the fold: reveal with a plain finder —
    // .last/.first throw while the lazy list has not built it yet.
    await reveal(tester, find.text('连接路径'));
    await tester.tap(find.text('连接路径').last);
    await frames(tester);
    await tester.tap(find.text('仅 Relay 中继').last);
    await frames(tester);
    expect(link.status.isConnected, isTrue);
    expect(link.inspections, 0);
    expect((await SharedPreferences.getInstance()).getString(RemoteTransportPolicyController.prefsKey), 'relayOnly');
    expect(find.text('按新路径重新连接'), findsOneWidget);
  });

  testWidgets('reconnect asks for confirmation and replaces only the active host link', (tester) async {
    final first = _InspectableLink(const HostLinkStatus(HostLinkPhase.connected, path: RelayPath.relay));
    final second = _InspectableLink(const HostLinkStatus(HostLinkPhase.connected, path: RelayPath.lan));
    var builds = 0;
    addTearDown(second.changes.close);
    await pump(tester, first, page: true, linkFactory: (ref, host) {
      final current = ++builds == 1 ? first : second;
      ref.onDispose(() => unawaited(current.close()));
      return current;
    });
    await reveal(tester, find.text('按新路径重新连接'));
    await tester.ensureVisible(find.text('按新路径重新连接'));
    await frames(tester);
    await tester.tap(find.text('按新路径重新连接'));
    await frames(tester);
    expect(first.closes, 0);
    await tester.tap(find.text('取消'));
    await frames(tester);
    expect(builds, 1);
    await tester.ensureVisible(find.text('按新路径重新连接'));
    await frames(tester);
    await tester.tap(find.text('按新路径重新连接'));
    await frames(tester);
    await tester.tap(find.widgetWithText(FilledButton, '按新路径重新连接'));
    await frames(tester);
    expect(builds, 2);
    expect(first.closes, 1);
  });

  testWidgets('restores persisted route preference', (tester) async {
    SharedPreferences.setMockInitialValues({
      ActiveHostController.prefsKey: _host.encode(),
      RemoteTransportPolicyController.prefsKey: 'relayOnly',
    });
    await pump(tester, _InspectableLink(HostLinkStatus.idle), page: true);
    await reveal(tester, find.text('连接路径'));
    expect(find.text('仅 Relay 中继'), findsOneWidget);
  });

  testWidgets('compact history is an opt-in searchable preference with delayed application explained', (tester) async {
    await pump(tester, _InspectableLink(HostLinkStatus.idle), page: true);
    final compact = find.byKey(const ValueKey('remote-compact-history'));
    await tester.scrollUntilVisible(compact, 300);
    await tester.pump();
    expect(SettingsIndex.spot('remote-compact-history'), isNotNull);
    expect(tester.widget<SettingsSwitchTile>(compact).value, isFalse);
    expect(find.textContaining('切换主机或重启 App 后生效'), findsOneWidget);
    await tester.tap(compact);
    await frames(tester);
    expect(tester.widget<SettingsSwitchTile>(compact).value, isTrue);
    expect((await SharedPreferences.getInstance()).getBool(RemoteCompactHistoryController.prefsKey), isTrue);
  });

  for (final path in [RelayPath.lan, RelayPath.p2p, RelayPath.turn, RelayPath.relay]) {
    testWidgets('connected host shows ${path.name} and opens network details', (tester) async {
      final link = _InspectableLink(HostLinkStatus(HostLinkPhase.connected, path: path));
      await pump(tester, link, page: true);
      expect(find.text('已连接 · ${path.label} · 端到端加密'), findsOneWidget);
      final entry = find.byKey(const ValueKey('remote-network-mac'));
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await frames(tester);
      final sheet = find.byType(RemoteNetworkDetailsSheet);
      expect(sheet, findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Workstation')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('DSH Remote')), findsOneWidget);
      expect(find.text(path.label), findsWidgets);
      expect(find.text('未测量'), findsNWidgets(2));
      expect(link.inspections, 0, reason: 'opening details does not continuously probe the connection');
    });
  }

  testWidgets('measurement is on demand and shows actual timing', (tester) async {
    final link = _InspectableLink(
      const HostLinkStatus(
        HostLinkPhase.connected,
        path: RelayPath.lan,
        network: RemoteNetworkStatus(path: RelayPath.lan, connectDuration: Duration(milliseconds: 315)),
      ),
    );
    final pending = Completer<RemoteNetworkStatus?>();
    link.inspect = () => pending.future;
    await pump(tester, link);
    expect(find.text('315 毫秒'), findsOneWidget);
    expect(find.text('未测量'), findsOneWidget);
    await tester.tap(find.text('刷新网络信息 / 测量延迟'));
    await frames(tester);
    expect(find.text('正在测量…'), findsOneWidget);
    expect(link.inspections, 1);
    pending.complete(
      const RemoteNetworkStatus(
        path: RelayPath.p2p,
        connectDuration: Duration(milliseconds: 315),
        roundTripTime: Duration(milliseconds: 47),
      ),
    );
    await frames(tester);
    expect(find.text('47 毫秒'), findsOneWidget);
    expect(find.text(RelayPath.p2p.label), findsOneWidget);
    expect(link.status.isConnected, isTrue);
  });

  testWidgets('selected IPv6 and ICE protocol are visible without candidate addresses', (tester) async {
    final link = _InspectableLink(
      const HostLinkStatus(
        HostLinkPhase.connected,
        path: RelayPath.p2p,
        network: RemoteNetworkStatus(
          path: RelayPath.p2p,
          localIpVersion: NetworkIpVersion.ipv6,
          remoteIpVersion: NetworkIpVersion.ipv6,
          iceProtocol: NetworkIceProtocol.udp,
        ),
      ),
    );
    await pump(tester, link);
    expect(find.text('IPv6'), findsNWidgets(2));
    expect(find.text('UDP'), findsOneWidget);
    expect(find.text('手机 ICE IP 版本'), findsOneWidget);
    expect(find.text('主机 ICE IP 版本'), findsOneWidget);
    expect(link.inspections, 0);
    link.emit(const HostLinkStatus(HostLinkPhase.reconnecting));
    await frames(tester);
    expect(find.text('IPv6'), findsNothing);
    expect(find.text('UDP'), findsNothing);
  });

  testWidgets('Relay never borrows IP metadata from a previous ICE path', (tester) async {
    final link = _InspectableLink(
      const HostLinkStatus(
        HostLinkPhase.connected,
        path: RelayPath.relay,
        network: RemoteNetworkStatus(
          path: RelayPath.relay,
          localIpVersion: NetworkIpVersion.ipv6,
          iceProtocol: NetworkIceProtocol.udp,
        ),
      ),
    );
    await pump(tester, link);
    expect(find.text('IPv6'), findsNothing);
    expect(find.text('UDP'), findsNothing);
    expect(find.text('手机 ICE IP 版本'), findsNothing);
  });

  testWidgets('unknown fallback and measurement failure never expose technical data', (tester) async {
    final link = _InspectableLink(
      const HostLinkStatus(
        HostLinkPhase.connected,
        path: RelayPath.relay,
        network: RemoteNetworkStatus(path: RelayPath.relay, fallbackReason: 'token=secret 192.168.0.1 SDP'),
      ),
    );
    link.inspect = () async => throw StateError('token=secret 192.168.0.1 SDP');
    await pump(tester, link);
    expect(find.text('回落原因'), findsOneWidget);
    expect(find.textContaining('token='), findsNothing);
    await tester.tap(find.text('刷新网络信息 / 测量延迟'));
    await frames(tester);
    expect(find.text('暂时无法测量，可以稍后重试'), findsOneWidget);
    expect(find.textContaining('192.168'), findsNothing);
    expect(find.textContaining('SDP'), findsNothing);
    expect(link.status.isConnected, isTrue);
  });

  group('without a direct path to try (HarmonyOS)', () {
    final zh = lookupL10n(AppLocale.zhCN);
    _InspectableLink relayOnly() => _InspectableLink(
      const HostLinkStatus(
        HostLinkPhase.connected,
        path: RelayPath.relay,
        network: RemoteNetworkStatus(path: RelayPath.relay, fallbackReason: 'webrtcUnavailable'),
      ),
    );

    testWidgets('on HarmonyOS: the relay is simply how this version connects', (tester) async {
      await pump(tester, relayOnly(), os: 'ohos');
      expect(find.textContaining(zh.remoteRouteHint), findsOneWidget);
      expect(find.text(zh.remoteRouteAutomatic), findsOneWidget);
      expect(find.text(zh.harmonyNetworkFallbackRelayOnly), findsOneWidget);
      expect(find.textContaining('LAN → P2P'), findsNothing);
      expect(find.text(zh.remoteNetworkFallbackWebrtcUnavailable), findsNothing);
    });

    testWidgets('on Android: the order it tries, and the device at fault', (tester) async {
      await pump(tester, relayOnly(), os: 'android');
      expect(find.textContaining(zh.remoteRouteHint), findsOneWidget);
      expect(find.text(zh.remoteRouteAutomatic), findsOneWidget);
      expect(find.text(zh.remoteNetworkFallbackWebrtcUnavailable), findsOneWidget);
    });
  });

  testWidgets('fallback codes are explained in the current language', (tester) async {
    final link = _InspectableLink(
      const HostLinkStatus(
        HostLinkPhase.connected,
        path: RelayPath.relay,
        network: RemoteNetworkStatus(path: RelayPath.relay, fallbackReason: 'turnTimeout'),
      ),
    );
    await pump(tester, link);
    expect(find.text('TURN 连接超时，已使用 Relay 中继'), findsOneWidget);
    expect(find.text('turnTimeout'), findsNothing);
    AppLocale.use(AppLocale.en);
    await tester.pumpWidget(const SizedBox.shrink());
    await frames(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const Scaffold(body: RemoteNetworkDetailsSheet(host: _host)),
        brightness: Brightness.light,
        overrides: [
          hostLinkProvider.overrideWith((ref, host) => link),
          hostNameProvider.overrideWith((ref, host) => 'Workstation'),
        ],
      ),
    );
    await frames(tester);
    expect(find.text('TURN timed out; using Relay.'), findsOneWidget);
  });

  testWidgets('disconnect clears measurements and ignores a late result', (tester) async {
    final pending = Completer<RemoteNetworkStatus?>();
    final link = _InspectableLink(const HostLinkStatus(HostLinkPhase.connected, path: RelayPath.lan));
    link.inspect = () => pending.future;
    await pump(tester, link);
    await tester.tap(find.text('刷新网络信息 / 测量延迟'));
    await frames(tester);
    link.emit(const HostLinkStatus(HostLinkPhase.reconnecting));
    await frames(tester);
    pending.complete(const RemoteNetworkStatus(path: RelayPath.lan, roundTripTime: Duration(milliseconds: 12)));
    await frames(tester);
    expect(find.text('12 毫秒'), findsNothing);
    expect(find.text('连接已断开，重新连接后可测量'), findsOneWidget);
    expect(find.text('尚未确认'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
  });
}
