import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/ui/common/capsule_chip.dart';
import 'package:dsh_app/ui/plugins/installed_tab.dart';
import 'package:dsh_app/ui/plugins/plugin_detail_sheet.dart';
import 'package:dsh_app/ui/plugins/plugin_manager_overview.dart';
import 'package:dsh_app/ui/plugins/plugins_screen.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import 'support/fake_plugin_host.dart';

final _bundles = [
  bundleJson(
    '@openviking/dsh-memory-plugin',
    version: '0.5.36',
    title: {'zh': 'OpenViking 记忆', 'en': 'OpenViking Memory'},
    description: '跨会话记忆、项目上下文与技能检索',
  ),
  bundleJson(
    'iterate-plugin',
    version: '3.22.0',
    title: {'zh': 'Iterate 代码迭代', 'en': 'Iterate'},
    description: '代码审查、原子修复与验证记录',
  ),
  bundleJson(
    '@linxin666/dsh-ssh',
    version: '0.4.13',
    enabled: false,
    title: {'zh': 'SSH 远程工具', 'en': 'SSH Tools'},
    description: '管理主机连接、远程命令和文件传输',
  ),
  bundleJson('shortcut-tools', error: {'code': 'not-bundle'}, title: {'zh': '快捷工具箱', 'en': 'Quick Tools'}),
];

final _index = <String, Object?>{
  'format': 1,
  'title': 'DSH Go',
  'plugins': [
    for (final (name, title, version, summary) in [
      ('@openviking/dsh-memory-plugin', 'OpenViking 记忆', '0.5.38', '跨会话记忆、项目上下文与技能检索'),
      ('iterate-plugin', 'Iterate 代码迭代', '3.22.0', '多维代码审查，逐项修复并验证，保留完整记录。'),
      ('@linxin666/dsh-ssh', 'SSH 远程工具', '0.4.14', '在当前主机管理 SSH 连接、远程命令与文件。'),
      ('dshgo-context-panel', '上下文监控', '0.1.3', '查看上下文占用、调用趋势和工具活动。'),
    ])
      {
        'name': name,
        'title': title,
        'description': summary,
        'versions': [
          {
            'version': version,
            'publishTimestamp': 1796688000,
            'source': {'type': 'npm'},
          },
        ],
      },
  ],
};

MarketCatalog get _catalog => MarketCatalog(parseMarketIndex(_index, Uri.parse(officialIndexUrl)));

void main() {
  test('update count excludes catalogue entries that are not installed', () {
    final available = PluginBundle.fromJson(
      bundleJson('@openviking/dsh-memory-plugin', version: '0.5.36', installed: false, optional: true),
    );
    expect(hasPluginUpdate(available, _catalog), isFalse);
    expect(hasPluginUpdate(PluginBundle.fromJson(_bundles.first), _catalog), isTrue);
  });

  test('uninstalled optional bundles are available items, not disabled or broken installs', () {
    final available = PluginBundle.fromJson(
      bundleJson(
        '@deepseek-ai/dsh-example',
        installed: false,
        official: true,
        enabled: false,
        availability: 'missing',
        installTarget: {'spec': '@deepseek-ai/dsh-example@1.0.0'},
      ),
    );
    expect(available.isOnDemand, isTrue);
    expect(matchesPluginFilter(available, InstalledPluginFilter.disabled, _catalog), isFalse);
    expect(matchesPluginFilter(available, InstalledPluginFilter.problems, _catalog), isFalse);
  });

  late FakePluginCarrier carrier;
  late DshClient client;
  final boundaryKey = GlobalKey();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    carrier = FakePluginCarrier()..handlers['pluginManager/listBundles'] = (_) => _bundles;
    client = DshClient.withCarrier(carrier);
  });
  tearDown(() => client.close());

  Future<void> pump(
    WidgetTester tester, {
    PluginsTab tab = PluginsTab.installed,
    Brightness brightness = Brightness.light,
    OfficialMarketFetcher? official,
    double width = 390,
    double textScale = 1,
  }) async {
    usePhoneView(tester);
    tester.view.physicalSize = Size(width * 2, 1688);
    await tester.pumpWidget(
      testApp(
        RepaintBoundary(
          key: boundaryKey,
          child: MediaQuery(
            data: MediaQueryData.fromView(tester.view).copyWith(textScaler: TextScaler.linear(textScale)),
            child: PluginsScreen(initialTab: tab),
          ),
        ),
        brightness: brightness,
        overrides: pluginOverrides(
          fakeHost(client, kind: HostKind.ssh, label: '开发主机 · SSH'),
          index: _index,
          official: official ?? () async => _catalog,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Set<String> shown(WidgetTester tester) =>
      tester.widgetList<BundleTile>(find.byType(BundleTile)).map((tile) => tile.bundle.name).toSet();

  testWidgets('filters use host inventory and search together without writes', (tester) async {
    await pump(tester);
    final reads = carrier.argsOf('pluginManager/listBundles').length;
    await tester.tap(find.widgetWithText(CapsuleChoiceChip, '已停用'));
    await tester.pumpAndSettle();
    expect(shown(tester), {'@linxin666/dsh-ssh'});
    await tester.enterText(find.byType(TextField), 'memory');
    await tester.pumpAndSettle();
    expect(shown(tester), isEmpty);
    expect(find.text('没有匹配的插件'), findsOneWidget);
    expect(carrier.argsOf('pluginManager/listBundles'), hasLength(reads));
    expect(carrier.argsOf('pluginManager/setBundleEnabled'), isEmpty);
  });

  testWidgets('attention filter shows broken plugins and leaves their detail reachable', (tester) async {
    await pump(tester);
    await tester.tap(find.widgetWithText(CapsuleChoiceChip, '需处理'));
    await tester.pumpAndSettle();
    expect(shown(tester), {'shortcut-tools'});
    await tester.tap(find.text('快捷工具箱'));
    await tester.pumpAndSettle();
    expect(find.byType(BundleSheet), findsOneWidget);
    expect(carrier.argsOf('pluginManager/removeBundle'), isEmpty);
  });

  testWidgets('updates lists installed older versions and reviews before installation', (tester) async {
    await pump(tester, tab: PluginsTab.updates);
    expect(shown(tester), {'@openviking/dsh-memory-plugin', '@linxin666/dsh-ssh'});
    expect(find.text('查看更新 0.5.38'), findsOneWidget);
    await tester.tap(find.text('查看更新 0.5.38'));
    await tester.pumpAndSettle();
    expect(find.byType(MarketPluginSheet), findsOneWidget);
    expect(carrier.argsOf('pluginManager/installBundle'), isEmpty);
    expect(carrier.argsOf('pluginManager/setBundleEnabled'), isEmpty);
  });

  testWidgets('catalogue failure cannot be reported as no updates', (tester) async {
    await pump(tester, tab: PluginsTab.updates, official: () async => throw const SocketException('offline'));
    expect(find.byType(PluginsErrorCard), findsOneWidget);
    expect(find.text('目录内暂无可用更新'), findsNothing);
    expect(shown(tester), isEmpty);
  });

  testWidgets('unknown installed version is not advertised as an update', (tester) async {
    carrier.handlers['pluginManager/listBundles'] = (_) => [
      bundleJson('@openviking/dsh-memory-plugin', version: null),
      bundleJson('dshgo-context-panel', version: '0.1.3'),
    ];
    await pump(tester, tab: PluginsTab.updates);
    expect(shown(tester), isEmpty);
    expect(find.text('目录内暂无可用更新'), findsOneWidget);
  });

  for (final tab in PluginsTab.values) {
    testWidgets('$tab fits narrow screens with large text', (tester) async {
      await pump(tester, tab: tab, width: 320, textScale: 1.5);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  // These are the production Flutter widgets, with explicitly simulated host data.
  // Set DSH_PLUGIN_PREVIEW_DIR to export screenshots while running the test.
  for (final brightness in Brightness.values) {
    for (final tab in PluginsTab.values) {
      testWidgets('render $tab $brightness', (tester) async {
        await pump(tester, tab: tab, brightness: brightness);
        expect(tester.takeException(), isNull);
        final output = Platform.environment['DSH_PLUGIN_PREVIEW_DIR'];
        if (output != null) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(boundaryKey));
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            await Directory(output).create(recursive: true);
            await File('$output/plugins_${tab.name}_${brightness.name}.png').writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      });
    }
  }
}
