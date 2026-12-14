import 'dart:async';

import 'package:dsh_app/plugins/seams/seams.dart';
import 'package:dsh_app/state/plugin_config/plugin_config_memory.dart';
import 'package:dsh_app/state/plugin_config/plugin_config_state.dart';
import 'package:dsh_app/ui/common/list_page_row.dart';
import 'package:dsh_app/ui/plugins/config/plugin_config_page.dart';
import 'package:dsh_app/ui/plugins/plugin_detail_sheet.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine_settings/support.dart';
import 'support.dart';

const _package = '@acme/dsh-weather';

class _DelayedConfig extends MemoryPluginConfigApi {
  _DelayedConfig(super.entries);

  Completer<void> pending = Completer<void>();
  bool fail = false;

  void release() => pending.complete();

  @override
  Future<PluginConfigCatalog> describe() async {
    await pending.future;
    if (fail) throw StateError('fixture configuration read failed');
    return super.describe();
  }
}

Finder _settingsRow() => find.descendant(
  of: find.byType(BundleSheet),
  matching: find.byWidgetPredicate((w) => w is ListPageRow && w.icon == AppIcons.configure),
);

Future<ProviderContainer> _open(WidgetTester tester, PluginConfigApi? api, {bool hasSeat = true}) async {
  final host = FakeSettingsHost()..bundles = [configBundles()[2]];
  final client = DshClient.withCarrier(host);
  addTearDown(client.close);
  final bundle = PluginBundle.fromJson(host.bundles.single);
  await pumpPage(
    tester,
    Builder(
      builder: (context) => Center(
        child: TextButton(onPressed: () => showBundleSheet(context, bundle), child: const Text('open')),
      ),
    ),
    overrides: [
      ...engineOverrides(client),
      pluginConfigApiProvider.overrideWithValue(api),
      seatInventoryProvider.overrideWithValue(
        hasSeat ? const SeatInventory(
          tier: ClientInventoryTier.bridge,
          routeGuard: true,
          webReachable: true,
          packages: {
            _package: PluginClientInfo(
              package: _package,
              hasClient: true,
              installed: true,
              enabled: true,
              rowIds: ['weather'],
            ),
          },
          occupancy: {
            Slots.bundleConfig: [SlotOccupant(slot: Slots.bundleConfig, package: _package, cell: _package)],
          },
        ) : null,
      ),
      islandBudgetProvider.overrideWithValue(const NoIslandBudget()),
    ],
  );
  await tester.tap(find.text('open'));
  await flush(tester);
  return ProviderScope.containerOf(tester.element(find.byType(BundleSheet)));
}

Future<void> _checkPanelFallback(WidgetTester tester) async {
  final row = tester.widget<ListPageRow>(_settingsRow());
  expect(row.onTap, isNotNull);
  expect(row.meta, isNull);
  await tester.tap(_settingsRow());
  await settle(tester);
  // The fixture's carrier has no direct HTTP address and the sheet has no Scaffold.
  expect(find.widgetWithText(AlertDialog, '远程中继连接暂不支持直开面板，请从「网页版」进入插件设置'), findsOneWidget);
  expect(find.byType(PluginConfigPage), findsNothing);
  await tester.tap(find.widgetWithText(TextButton, '关闭'));
  await settle(tester);
  expect(find.byType(AlertDialog), findsNothing);
  expect(find.byType(BundleSheet), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a pending configuration cannot send an early settings tap to DSH Web', (tester) async {
    final api = _DelayedConfig([weatherEntry()]);
    final container = await _open(tester, api);
    expect(container.read(pluginConfigProvider).isLoading, isTrue);
    expect(container.read(pluginConfigProvider).hasValue, isFalse);
    final pending = tester.widget<ListPageRow>(_settingsRow());
    await tester.tap(_settingsRow());

    api.release();
    await flush(tester);
    expect(container.read(pluginConfigProvider).value!.isPlugin('weather'), isTrue);
    await tester.tap(_settingsRow());
    await flush(tester);
    expect(find.byType(PluginConfigPage), findsOneWidget);
    expect(pending.onTap, isNull);
    expect(pending.meta, '正在加载');
  });

  testWidgets('without a config seat the web fallback waits for the first catalog', (tester) async {
    final api = _DelayedConfig([weatherEntry()]);
    final container = await _open(tester, api, hasSeat: false);
    expect(container.read(pluginConfigProvider).isLoading, isTrue);
    expect(find.text('打开设置面板'), findsNothing);
    api.release();
    await flush(tester);
    expect(tester.widget<ListPageRow>(_settingsRow()).title, '设置');
    await tester.tap(_settingsRow());
    await flush(tester);
    expect(find.byType(PluginConfigPage), findsOneWidget);
  });

  testWidgets('a confirmed catalog without fields offers the web settings panel', (tester) async {
    final api = _DelayedConfig([]);
    await _open(tester, api);
    api.release();
    await flush(tester);
    await _checkPanelFallback(tester);
  });

  testWidgets('a failed first read keeps the web settings fallback', (tester) async {
    final api = _DelayedConfig([])..fail = true;
    final container = await _open(tester, api);
    api.release();
    await flush(tester);
    expect(container.read(pluginConfigProvider).hasError, isTrue);
    await _checkPanelFallback(tester);
  });

  testWidgets('an unavailable configuration source keeps the web settings fallback', (tester) async {
    final container = await _open(tester, null);
    expect(container.read(pluginConfigProvider).isLoading, isFalse);
    expect(container.read(pluginConfigProvider).hasValue, isTrue);
    expect(container.read(pluginConfigProvider).value, isNull);
    await _checkPanelFallback(tester);
  });

  for (final hasFields in [true, false]) {
    testWidgets('a refresh keeps a known ${hasFields ? 'native' : 'web'} settings entry usable', (
      tester,
    ) async {
      final api = _DelayedConfig(hasFields ? [weatherEntry()] : [])..release();
      final container = await _open(tester, api);
      api.pending = Completer<void>();
      container.invalidate(pluginConfigProvider);
      await flush(tester);
      expect(container.read(pluginConfigProvider).isLoading, isTrue);
      expect(container.read(pluginConfigProvider).hasValue, isTrue);
      if (hasFields) {
        final refreshing = tester.widget<ListPageRow>(_settingsRow());
        expect(refreshing.onTap, isNotNull);
        expect(refreshing.meta, isNull);
        await tester.tap(_settingsRow());
        await flush(tester);
        expect(find.byType(PluginConfigPage), findsOneWidget);
      } else {
        await _checkPanelFallback(tester);
      }
      api.release();
      await flush(tester);
    });
  }
}
