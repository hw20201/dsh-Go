import 'dart:async';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/network_details_sheet.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shell/golden_harness.dart';

const _host = HostRef.direct('workstation');
const _name = 'Workstation';
const _detailsKey = ValueKey('identity-host-details');
const _switcherKey = ValueKey('identity-host-switcher');

class _ActiveHost extends ActiveHostController {
  _ActiveHost(this.initial);

  final HostRef initial;

  @override
  HostRef build() => initial;

  void emit(HostRef host) => state = host;
}

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  HostRef host = _host,
  HostLinkStatus status = const HostLinkStatus(HostLinkPhase.connected),
  Stream<HostLinkStatus> changes = const Stream.empty(),
  VoidCallback? onHost,
  VoidCallback? onWatchLink,
  double scale = 1,
}) async {
  usePhoneSurface(tester);
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      overrides: [
        activeHostProvider.overrideWith(() => _ActiveHost(host)),
        hostLinkProvider.overrideWith((ref, host) {
          throw StateError('identity details must observe status without opening or probing a link');
        }),
        hostNameProvider.overrideWith((ref, host) => host.isLocal ? '本机' : _name),
        hostLinkStatusProvider.overrideWith((ref, host) async* {
          onWatchLink?.call();
          yield status;
          yield* changes;
        }),
        localRuntimeProvider.overrideWith(
          () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
        ),
      ],
      home: Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: Align(
              alignment: Alignment.bottomLeft,
              child: SizedBox(
                width: 320,
                child: IdentityBar(
                  onHost: onHost ?? () {},
                  onFeatures: () {},
                  onSettings: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _frames(tester);
  return ProviderScope.containerOf(tester.element(find.byType(IdentityBar)));
}

void main() {
  setUp(() => AppLocale.use(AppLocale.zhCN));

  for (final path in RelayPath.values) {
    testWidgets('direct details ignore legacy ${path.name} metadata; name still switches hosts', (tester) async {
      var switches = 0;
      await _pump(
        tester,
        status: HostLinkStatus(
          HostLinkPhase.connected,
          path: RelayPath.direct,
          network: RemoteNetworkStatus(
            path: path,
            connectDuration: const Duration(milliseconds: 315),
            roundTripTime: const Duration(milliseconds: 47),
            fallbackReason: path == RelayPath.relay ? 'turnTimeout' : null,
          ),
        ),
        onHost: () => switches++,
      );
      final footer = find.byType(IdentityBar);
      expect(find.descendant(of: footer, matching: find.text('已连接')), findsOneWidget);
      expect(find.descendant(of: footer, matching: find.text(path.label)), findsNothing);
      await tester.tap(find.byKey(_switcherKey));
      await _frames(tester);
      expect(switches, 1);
      expect(find.byType(RemoteNetworkDetailsSheet), findsNothing);

      final button = find.byKey(_detailsKey);
      expect(tester.getSize(button), const Size.square(44));
      expect(tester.getRect(button).right, lessThanOrEqualTo(tester.getRect(find.byKey(_switcherKey)).left));
      await tester.tap(button);
      await _frames(tester);
      expect(switches, 1, reason: 'the icon must not also invoke the host switcher');
      final sheet = find.byType(RemoteNetworkDetailsSheet);
      expect(tester.widget<RemoteNetworkDetailsSheet>(sheet).host, _host);
      expect(find.descendant(of: sheet, matching: find.text(_name)), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text(appL10n.stateDirect)), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('已连接')), findsOneWidget);
      expect(find.text('DSH Remote'), findsNothing);
      if (path != RelayPath.direct) expect(find.descendant(of: sheet, matching: find.text(path.label)), findsNothing);
      expect(find.text('315 毫秒'), findsNothing);
      expect(find.text('47 毫秒'), findsNothing);
      if (path == RelayPath.relay) expect(find.text('TURN 连接超时，已使用 Relay 中继'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a connected direct host does not invent a measured P2P route', (tester) async {
    await _pump(tester);
    final footer = find.byType(IdentityBar);
    expect(find.descendant(of: footer, matching: find.text('已连接')), findsOneWidget);
    expect(find.descendant(of: footer, matching: find.text(RelayPath.p2p.label)), findsNothing);
    await tester.tap(find.byKey(_detailsKey));
    await _frames(tester);
    final sheet = find.byType(RemoteNetworkDetailsSheet);
    expect(find.descendant(of: sheet, matching: find.text(appL10n.stateDirect)), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('已连接')), findsOneWidget);
    expect(find.text(RelayPath.p2p.label), findsNothing);
    expect(find.text('47 毫秒'), findsNothing);
  });

  testWidgets('reconnecting details report live host status without legacy route measurements', (tester) async {
    final changes = StreamController<HostLinkStatus>.broadcast(sync: true);
    addTearDown(changes.close);
    await _pump(
      tester,
      status: const HostLinkStatus(HostLinkPhase.connected, path: RelayPath.p2p),
      changes: changes.stream,
    );
    changes.add(
      const HostLinkStatus(
        HostLinkPhase.reconnecting,
        path: RelayPath.p2p,
        network: RemoteNetworkStatus(path: RelayPath.p2p, roundTripTime: Duration(milliseconds: 47)),
      ),
    );
    await _frames(tester);
    final footer = find.byType(IdentityBar);
    expect(find.descendant(of: footer, matching: find.text('重新连接中')), findsOneWidget);
    expect(find.descendant(of: footer, matching: find.text(RelayPath.p2p.label)), findsNothing);
    await tester.tap(find.byKey(_detailsKey));
    await _frames(tester);
    final sheet = find.byType(RemoteNetworkDetailsSheet);
    expect(find.descendant(of: sheet, matching: find.text('重新连接中')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text(appL10n.stateDirect)), findsOneWidget);
    expect(find.text(RelayPath.p2p.label), findsNothing);
    expect(find.text('47 毫秒'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('an unselected remote host opens the host chooser, not engine details', (tester) async {
    var switches = 0;
    var linkWatches = 0;
    await _pump(
      tester,
      host: HostRef.local,
      onHost: () => switches++,
      onWatchLink: () => linkWatches++,
    );
    expect(find.byTooltip('本机引擎'), findsNothing);
    expect(find.byTooltip('网络详情'), findsNothing);
    await tester.tap(find.byKey(_detailsKey));
    await _frames(tester);
    expect(switches, 1);
    expect(linkWatches, 0);
    expect(find.byType(RemoteNetworkDetailsSheet), findsNothing);
    await tester.tap(find.byKey(_switcherKey));
    expect(switches, 2);
  });

  testWidgets('SSH details do not claim automatic routing or expose a synthetic P2P measurement', (tester) async {
    await _pump(
      tester,
      host: const HostRef.ssh('ssh-workstation'),
      status: const HostLinkStatus(
        HostLinkPhase.connected,
        path: RelayPath.p2p,
        network: RemoteNetworkStatus(path: RelayPath.p2p, roundTripTime: Duration(milliseconds: 47)),
      ),
    );
    await tester.tap(find.byKey(_detailsKey));
    await _frames(tester);
    final sheet = find.byType(RemoteNetworkDetailsSheet);
    expect(find.descendant(of: sheet, matching: find.text(_name)), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('SSH')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text(appL10n.hostDetailsConnectionType)), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('已连接')), findsOneWidget);
    expect(find.text(appL10n.remoteNetworkAutomatic), findsNothing);
    expect(find.text(RelayPath.p2p.label), findsNothing);
    expect(find.text('47 毫秒'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('an open sheet keeps the host whose icon was tapped', (tester) async {
    final container = await _pump(tester, status: const HostLinkStatus(HostLinkPhase.connected, path: RelayPath.lan));
    await tester.tap(find.byKey(_detailsKey));
    await _frames(tester);
    (container.read(activeHostProvider.notifier) as _ActiveHost).emit(HostRef.local);
    await _frames(tester);
    final sheet = find.byType(RemoteNetworkDetailsSheet);
    expect(container.read(activeHostProvider), HostRef.local);
    expect(tester.widget<RemoteNetworkDetailsSheet>(sheet).host, _host);
    expect(find.descendant(of: sheet, matching: find.text(_name)), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text(appL10n.stateDirect)), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('已连接')), findsOneWidget);
    expect(find.text(RelayPath.lan.label), findsNothing);
  });

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('details and host-switch targets stay separate at 320dp and ${scale}x text', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, scale: scale);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(_detailsKey)), const Size.square(44));
      expect(find.byTooltip('网络详情'), findsOneWidget);
      expect(tester.getSemantics(find.byKey(_detailsKey)).getSemanticsData().tooltip, '网络详情');
      expect(
        tester.getSemantics(find.byKey(_switcherKey)),
        isSemantics(isButton: true, hasTapAction: true, label: appL10n.shellCurrentHostLabel(_name, '已连接')),
      );
      semantics.dispose();
    });
  }
}
