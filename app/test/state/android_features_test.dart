// Platform-specific features stay gated in the catalog, search, links and
// permission pages. The settings hub and first-run remote host connection no
// longer expose local setup; HarmonyOS still goes straight to the relay.

import 'package:dsh_app/links/page_links.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/remote/relay/dsh_remote_backend.dart';
import 'package:dsh_app/remote/relay/webrtc_peer.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/features_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/access/access_pick_page.dart';
import 'package:dsh_app/ui/features/all_features_page.dart';
import 'package:dsh_app/ui/features/feature_catalog.dart';
import 'package:dsh_app/ui/features/permission_page.dart';
import 'package:dsh_app/ui/notify/background_net_host.dart';
import 'package:dsh_app/ui/notify/background_pause_host.dart';
import 'package:dsh_app/ui/onboarding/runtime_choice.dart';
import 'package:dsh_app/ui/pets/ios_pet_pip_section.dart';
import 'package:dsh_app/ui/pets/overlay_settings_tile.dart';
import 'package:dsh_app/ui/pets/pet_settings_page.dart';
import 'package:dsh_app/ui/plugins/native/native_taps.dart' show openNativePage;
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/settings/appearance/app_icon_picker.dart';
import 'package:dsh_app/ui/settings/appearance/appearance_page.dart';
import 'package:dsh_app/ui/settings/appearance/icon_shortcut_sheet.dart';
import 'package:dsh_app/ui/settings/appearance/launch_screen_section.dart';
import 'package:dsh_app/ui/settings/appearance/wallpaper_section.dart';
import 'package:dsh_app/ui/settings/background_guide_page.dart';
import 'package:dsh_app/ui/settings/index/spot_anchor.dart';
import 'package:dsh_app/ui/settings/index/spots.dart';
import 'package:dsh_app/ui/settings/performance_page.dart';
import 'package:dsh_app/ui/settings/search/settings_search.dart';
import 'package:dsh_app/ui/settings/search/settings_search_page.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/settings/system_access_page.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../onboarding/parallel_setup_support.dart';
import '../pets/support.dart' show FixedPetPrefs, diskPack;
import '../settings/host_support.dart' show FixedActiveHost, FixedHosts;
import '../safe_mode/support.dart' show FakeBridge;
import '../shell/golden_harness.dart';

const _pages = <String>{};
const _rows = {'pet-outside-app', 'pet-display-when', 'feel-sounds', 'feel-launch-sound'};

final _zh = lookupL10n(AppLocale.zhCN);
final _en = lookupL10n(AppLocale.en);

List<Override> _on({required bool android, String? os, RuntimeStatus status = runningStatus}) => [
  operatingSystemProvider.overrideWithValue(os ?? (android ? 'android' : 'ohos')),
  activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
  hostsProvider.overrideWith(FixedHosts.new),
  localRuntimeProvider.overrideWith(() => FakeRuntime(LocalRuntimeState(loaded: true, status: status))),
  settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
];

/// A surface tall enough that a list page builds every row.
Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required bool android,
  String? os,
  List<Override> overrides = const [],
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 3600 * 2);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    goldenApp(
      home: home,
      brightness: Brightness.light,
      overrides: [
        ..._on(android: android, os: os),
        ...overrides,
      ],
    ),
  );
  await tester.pumpAndSettle();
}

class _NotExempt extends FakeBridge {
  @override
  Future<bool?> batteryExempt() async => false;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('everything but ohos and ios counts as Android, so tests run on the Android path', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(androidSystemFeaturesProvider), isTrue);
  });

  group('the index', () {
    test('Android\'s own is exactly these pages and rows', () {
      expect(
        {
          for (final spot in SettingsIndex.spots)
            if (SettingsIndex.androidOnly(spot)) spot.id,
        },
        {..._pages, ..._rows},
      );
    });

    test('links to them are known by name', () {
      for (final id in ['phone', 'phone-unlocks', 'phone-confirm', 'phone-files']) {
        expect(pageLinkIds, isNot(contains(id)), reason: id);
      }
      for (final id in ['engine', 'appearance', 'dark-mode', 'background', 'system-permissions', 'nope']) {
        expect(SettingsIndex.androidOnlyLink(id), isFalse, reason: id);
      }
    });

    test('HarmonyOS\'s own is 系统操作, without a local Linux environment', () {
      expect({
        for (final spot in SettingsIndex.spots)
          if (spot.ohosOnly) spot.id,
      }, <String>{});
      expect(pageLinkIds, isNot(contains('system-actions')));
      expect(SettingsIndex.ohosOnlyLink('phone'), isFalse);
    });
  });

  group('settings hub', () {
    const both = ['page:background', 'page:systemAccess'];

    for (final android in [true, false]) {
      testWidgets('background and system access remain, without local setup rows, with android=$android', (
        tester,
      ) async {
        await _pump(tester, const SettingsScreen(), android: android);
        for (final id in [...both, 'page:webSearch', 'page:privacy']) {
          expect(find.byKey(SpotKey(id)), findsOneWidget, reason: id);
        }
        for (final id in ['page:phone', 'page:systemActions', 'page:engine', 'page:linuxEnvironment']) {
          expect(find.byKey(SpotKey(id)), findsNothing, reason: id);
        }
        expect(find.text('手机操控'), findsNothing);
        expect(find.text(_zh.systemActionsTitle), findsNothing);
      });

      testWidgets('后台运行 reports the battery exemption with android=$android', (tester) async {
        await _pump(
          tester,
          const SettingsScreen(),
          android: android,
          overrides: [runtimeBridgeProvider.overrideWithValue(_NotExempt())],
        );
        expect(
          find.descendant(
            of: find.byKey(const SpotKey('page:background')),
            matching: find.text(_zh.hubValueNeedsSetup),
          ),
          android ? findsOneWidget : findsNothing,
        );
        expect(find.text(_zh.hubValueAllowed), findsNothing);
      });
    }
  });

  group('remote work catalog', () {
    for (final android in [true, false]) {
      testWidgets('remote work remains without phone control with android=$android', (tester) async {
        await _pump(tester, const AllFeaturesPage(), android: android);
        expect(find.text('手机操控'), findsNothing);
        expect(find.text(_zh.catalogSystemActions), findsNothing);
        expect(find.text(_zh.catalogModels), findsOneWidget);
        expect(find.byKey(const ValueKey('all-settings')), findsOneWidget);
      });
    }
  });

  group('search', () {
    List<String> ids(String q, {required bool android}) => [
      for (final h in searchSettings(
        q,
        spots: SettingsIndex.spots,
        features: featureSections,
        zh: _zh,
        en: _en,
        androidFeatures: android,
      ))
        h.spot?.id ?? 'feature:${h.feature!.id}',
    ];

    test('on Android: found by name in both languages', () {
      expect(ids('手机操控', android: true), isEmpty);
      expect(ids('phone control', android: true), isEmpty);
      expect(ids('后台', android: true), contains('page:background'));
      expect(ids('电池优化', android: true), contains('page:background'));
      expect(ids('桌面图标', android: true), contains('app-icon'));
      expect(ids('悬浮窗', android: true), contains('pet-outside-app'));
      expect(ids('系统操作', android: true), isNot(contains('page:systemActions')));
      expect(ids('日历', android: true), isNot(contains('page:systemActions')));
    });

    test('on HarmonyOS: the words for what isn\'t there don\'t lead to pages without it', () {
      for (final q in ['取色', 'wallpaper']) {
        expect(ids(q, android: false), isNot(contains('accent')), reason: q);
        expect(ids(q, android: true), contains('accent'), reason: q);
      }
      for (final q in ['悬浮', 'overlay']) {
        expect(ids(q, android: false), isNot(contains('page:pets')), reason: q);
        expect(ids(q, android: true), contains('page:pets'), reason: q);
      }
      expect(ids('主题色', android: false), contains('accent'));
      expect(ids('桌宠', android: false), contains('page:pets'));
    });

    test('what isn\'t there isn\'t promised for later', () {
      for (final l in [_zh, _en]) {
        for (final text in [l.harmonyPageUnavailable, l.harmonySearchUnavailable]) {
          expect(text, isNot(contains('暂时')), reason: text);
          expect(text, isNot(contains('yet')), reason: text);
        }
      }
    });

    test('the progress notification goes by its own name on HarmonyOS, the live activity on Android', () {
      for (final q in ['进度通知', '通知栏进度', '显示进度通知', 'progress notification']) {
        expect(ids(q, android: false), contains('notify-live'), reason: q);
        expect(ids(q, android: true), isNot(contains('notify-live')), reason: q);
      }
      for (final q in ['实时活动', '灵动岛', 'live activity']) {
        expect(ids(q, android: true), contains('notify-live'), reason: q);
        expect(ids(q, android: false), isNot(contains('notify-live')), reason: q);
      }
    });

    test('removed device and speech search terms stay absent on every platform', () {
      for (final android in [true, false]) {
        for (final q in ['手机操控', 'phone control', '系统操作', 'system actions', '朗读', 'TTS', '语音通话']) {
          expect(ids(q, android: android), isEmpty, reason: q);
        }
        expect(ids('语音输入', android: android), contains('page:voice'));
        expect(ids('TURN', android: android), contains('page:remote'));
      }
    });

    test('on HarmonyOS: nothing of Android\'s by any of its names, the rest as before', () {
      for (final spot in SettingsIndex.spots.where(SettingsIndex.androidOnly)) {
        for (final name in [spot.title(_zh), spot.title(_en)]) {
          final found = ids(name, android: false);
          expect(found.toSet().intersection({..._pages, ..._rows}), isEmpty, reason: name);
        }
      }
      expect(ids('深色', android: false), contains('dark-mode'));
      expect(ids('引擎', android: false), isNot(contains('page:engine')));
      expect(ids('远程主机', android: false), contains('page:remote'));
    });

    test('on HarmonyOS: 后台运行 by what happens there, not by a battery switch it hasn\'t got', () {
      for (final q in ['后台', '后台运行', '杀后台', '挂起', 'suspended']) {
        expect(ids(q, android: false), contains('page:background'), reason: q);
      }
      for (final q in ['电池优化', '自启动', 'autostart']) {
        expect(ids(q, android: false), isNot(contains('page:background')), reason: q);
      }
    });

    for (final android in [true, false]) {
      testWidgets('work search offers remote suggestions and no phone-control result with android=$android', (
        tester,
      ) async {
        await _pump(tester, const SettingsSearchPage(), android: android);
        expect(find.text(_zh.searchSuggestRemote), findsOneWidget);
        expect(find.text(_zh.searchSuggestWorkspaces), findsOneWidget);
        await tester.enterText(find.byType(TextField), '手机操控');
        await tester.pumpAndSettle();
        expect(find.text(_zh.searchNoResults), findsOneWidget);
        expect(find.text(_zh.harmonySearchUnavailable), findsNothing);
      });
    }
  });

  group('links', () {
    Widget? resolve(String id, {required bool android}) {
      final os = android ? 'android' : 'ohos';
      final container = ProviderContainer(overrides: [operatingSystemProvider.overrideWithValue(os)]);
      addTearDown(container.dispose);
      return container.read(pageLinkResolverProvider)(id, null);
    }

    test('only retained remote, background and access links resolve on either platform', () {
      for (final android in [true, false]) {
        for (final id in [
          'phone',
          'phone-files',
          'phone-unlocks',
          'phone-confirm',
          'system-actions',
          'companion',
          'voice-reading',
        ]) {
          expect(resolve(id, android: android), isNull, reason: id);
        }
        expect(resolve('background', android: android), isA<BackgroundGuidePage>());
        expect(resolve('system-permissions', android: android), isA<SystemAccessPage>());
        expect(resolve('remote', android: android), isA<RemoteScreen>());
      }
    });

    for (final android in [true, false]) {
      Future<void> open(WidgetTester tester, String page) async {
        usePhoneSurface(tester);
        await tester.pumpWidget(
          goldenApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) =>
                    TextButton(onPressed: () => openNativePage(context, ref, page), child: const Text('open')),
              ),
            ),
            brightness: Brightness.light,
            overrides: _on(android: android),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      testWidgets('a plugin cannot reopen removed phone pages with android=$android', (tester) async {
        for (final id in ['phone', 'phone-files', 'system-actions']) {
          await open(tester, id);
          expect(find.byType(PermissionPage), findsNothing);
          expect(pageForId(id, null), isNull);
        }
      });
    }
  });

  group('the line about the background', () {
    for (final android in [true, false]) {
      testWidgets('in the shell: one of them with android=$android', (tester) async {
        usePhoneSurface(tester);
        await tester.pumpWidget(
          goldenApp(
            home: HomeShell(chatBuilder: (_) => const SizedBox.expand()),
            brightness: Brightness.light,
            overrides: _on(android: android),
          ),
        );
        await tester.pump();
        expect(find.byType(BackgroundNetHost), android ? findsOneWidget : findsNothing);
        expect(find.byType(BackgroundPauseHost), android ? findsNothing : findsOneWidget);
        // Away from the shell before its first timers matter.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      });
    }
  });

  group('宠物设置', () {
    List<Override> pets() => [
      petPackProvider.overrideWith((ref, id) async => diskPack(id)),
      petPrefsProvider.overrideWith(() => FixedPetPrefs(const PetPrefs(loaded: true))),
    ];

    testWidgets('on Android: App 外显示', (tester) async {
      await _pump(tester, const PetSettingsPage(), android: true, overrides: pets());
      expect(find.byType(PetOverlaySettingsSection), findsOneWidget);
    });

    testWidgets('on HarmonyOS: the in-app pet\'s rows only', (tester) async {
      await _pump(tester, const PetSettingsPage(), android: false, overrides: pets());
      expect(find.byType(PetOverlaySettingsSection), findsNothing);
      expect(find.text(_zh.botsPetSize), findsOneWidget);
      expect(find.text(_zh.botsPetQuiet), findsOneWidget);
    });

    testWidgets('on iOS: the optional out-of-app pet section remains available', (tester) async {
      await _pump(tester, const PetSettingsPage(), android: false, os: 'ios', overrides: pets());
      expect(find.byType(IosPetPipSection), findsOneWidget);
      expect(find.byType(PetOverlaySettingsSection), findsNothing);
      expect(find.text(_zh.botsPetSize), findsOneWidget);
      expect(find.text(_zh.botsPetQuiet), findsOneWidget);
    });
  });

  group('主题', () {
    testWidgets('on Android: launcher icon, picture shortcut, launch screen', (tester) async {
      await _pump(tester, const AppearancePage(), android: true);
      expect(find.byType(AppIconPicker), findsOneWidget);
      expect(find.byType(IconShortcutTile), findsOneWidget);
      expect(find.byType(LaunchScreenSection), findsOneWidget);
    });

    testWidgets('on HarmonyOS: the launcher icon, picture shortcut and launch screen, the rest of the page stays', (
      tester,
    ) async {
      await _pump(tester, const AppearancePage(), android: false);
      expect(find.byType(AppIconPicker), findsOneWidget);
      expect(find.text(_zh.pluginsAppIcon), findsOneWidget);
      expect(find.byType(IconShortcutTile), findsOneWidget);
      expect(find.byType(LaunchScreenSection), findsOneWidget);
      expect(find.text(_zh.launchScreenTitle), findsOneWidget);
      expect(find.byType(ThemeModePicker), findsOneWidget);
      expect(find.byType(WallpaperSection), findsOneWidget);
    });
  });

  group('主题 on iOS', () {
    Future<void> pump(WidgetTester tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(390 * 2, 3600 * 2);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        goldenApp(
          home: const AppearancePage(),
          brightness: Brightness.light,
          overrides: _on(android: false, os: 'ios'),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('its own launch screen: Flutter draws it. No picture shortcut: nothing can pin one', (tester) async {
      await pump(tester);
      expect(find.byType(AppIconPicker), findsOneWidget);
      expect(find.byType(LaunchScreenSection), findsOneWidget);
      expect(find.byType(IconShortcutTile), findsNothing);
      expect(find.byType(WallpaperSection), findsOneWidget);
    });

    testWidgets('no 跟随壁纸: no wallpaper colour to follow', (tester) async {
      await pump(tester);
      expect(find.text(_zh.pluginsFollowWallpaper), findsNothing);
    });

    test('iOS: launch screen but no picture shortcut; HarmonyOS has both; neither offers local engine setup', () {
      List<String> ids(String q, {required bool ios}) => [
        for (final h in searchSettings(
          q,
          spots: SettingsIndex.spots,
          features: featureSections,
          zh: _zh,
          en: _en,
          androidFeatures: false,
          ios: ios,
        ))
          h.spot?.id ?? 'feature:${h.feature!.id}',
      ];
      expect(ids(_zh.launchScreenTitle, ios: true), contains('launch-screen'));
      expect(ids(_zh.iconShortcutRow, ios: true), isNot(contains('icon-shortcut')));
      expect(ids(_zh.launchScreenTitle, ios: false), contains('launch-screen'));
      expect(ids(_zh.iconShortcutRow, ios: false), contains('icon-shortcut'));
      for (final ios in [true, false]) {
        expect(ids('重置引擎', ios: ios), isNot(contains('engine-reset')));
        expect(ids(_zh.localEnvUninstall, ios: ios), isNot(contains('engine-uninstall')));
      }
    });
  });

  group('性能', () {
    Finder refreshRate() => find.byKey(const ValueKey('performance-refresh-rate'));

    testWidgets('on Android: the refresh rate choice', (tester) async {
      await _pump(tester, const PerformancePage(), android: true);
      expect(refreshRate(), findsOneWidget);
      expect(find.byKey(const ValueKey('performance-frame-cache')), findsNothing);
    });

    testWidgets('on HarmonyOS: the refresh rate choice too, and what max costs', (tester) async {
      await _pump(tester, const PerformancePage(), android: false);
      expect(refreshRate(), findsOneWidget);
      expect(find.text(_zh.performanceRefreshHintOhos), findsOneWidget);
      expect(find.byKey(const ValueKey('performance-blur')), findsOneWidget);
    });

    testWidgets('on HarmonyOS: the frame cache, on until it is turned off', (tester) async {
      await _pump(tester, const PerformancePage(), android: false);
      final row = find.byKey(const ValueKey('performance-frame-cache'));
      expect(row, findsOneWidget);
      expect(find.text(_zh.performanceFrameCache), findsOneWidget);
      expect(find.text(_zh.performanceFrameCacheHint), findsOneWidget);
      expect(tester.widget<Switch>(find.descendant(of: row, matching: find.byType(Switch))).value, isTrue);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.descendant(of: row, matching: find.byType(Switch))).value, isFalse);
    });
  });

  group('权限', () {
    List<Override> permission() => [
      activeConnectionProvider.overrideWithValue(const AsyncData(null)),
      permissionStateProvider.overrideWith((ref, id) => Future.error('offline')),
    ];

    testWidgets('on Android: no retired phone group', (tester) async {
      await _pump(tester, const PermissionPage(), android: true, overrides: permission());
      expect(find.text('手机'), findsNothing);
      expect(find.text('手机操控确认'), findsNothing);
    });

    testWidgets('on HarmonyOS: no phone group', (tester) async {
      await _pump(tester, const PermissionPage(), android: false, overrides: permission());
      expect(find.text('手机'), findsNothing);
      expect(find.text('手机操控确认'), findsNothing);
      expect(find.text('访问手机文件'), findsNothing);
    });
  });

  group('first run', () {
    for (final os in ['android', 'ohos']) {
      final platform = [operatingSystemProvider.overrideWithValue(os)];

      testWidgets('on $os: remote by default, without local setup; cancelling keeps the choice', (tester) async {
        final rig = await pumpGate(tester, overrides: platform);
        expect(find.byType(RuntimeChoiceView), findsOneWidget);
        expect(find.byType(RuntimeOptionCard), findsOneWidget);
        expect(tester.widget<RuntimeOptionCard>(find.byKey(const ValueKey('runtime-option-remote'))).selected, isTrue);
        expect(find.byKey(const ValueKey('runtime-option-local')), findsNothing);
        expect(find.byKey(const ValueKey('runtime-option-tavern')), findsNothing);
        expect(rig.engineStarts, isEmpty);
        await tester.tap(find.widgetWithText(FilledButton, _zh.commonContinue));
        await frames(tester);
        expect(find.byType(RemoteScreen), findsOneWidget);
        expect(rig.prefs.localDeclined, isFalse);
        expect(rig.prefs.setupStep, isNull);
        expect(rig.runtime.calls, isEmpty);

        Navigator.of(tester.element(find.byType(RemoteScreen))).pop();
        await frames(tester);
        expect(find.byType(RuntimeChoiceView), findsOneWidget);
        expect(rig.prefs.localDeclined, isFalse);
        expect(rig.runtime.calls, isEmpty);
      });

      testWidgets('on $os: the remote host card opens host selection without a local engine', (tester) async {
        final rig = await pumpGate(tester, overrides: platform);
        await tester.tap(find.byKey(const ValueKey('runtime-option-remote')));
        await frames(tester);
        expect(find.byType(RemoteScreen), findsOneWidget);
        expect(find.text('home'), findsNothing);
        expect(rig.prefs.localDeclined, isFalse);
        expect(rig.prefs.setupStep, isNull);
        expect(rig.runtime.calls, isEmpty);
        expect(rig.engineStarts, isEmpty);
      });
    }
  });

  group('optional access picker', () {
    for (final android in [true, false]) {
      testWidgets('retired phone control is absent, with android=$android', (tester) async {
        await _pump(
          tester,
          AccessPickPage(onPicked: (_) {}, onSkip: () {}),
          android: android,
        );
        expect(find.text('手机操控'), findsNothing);
        expect(find.text(_zh.accessFeatureAlerts), findsOneWidget);
        expect(find.text(_zh.accessFeatureVoice), findsOneWidget);
      });
    }
  });

  group('relay', () {
    DshRemoteRelayBackend backend({required bool webRtc}) {
      final container = ProviderContainer(
        overrides: [
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
          webRtcAvailableProvider.overrideWithValue(webRtc),
        ],
      );
      addTearDown(container.dispose);
      return container.read(relayBackendProvider) as DshRemoteRelayBackend;
    }

    test('on Android: direct first', () {
      final relay = backend(webRtc: true);
      expect(relay.peerConnector, flutterPeerConnector);
      expect(relay.account.peerConnector, flutterPeerConnector);
    });

    test('on HarmonyOS: straight to the relay', () {
      final relay = backend(webRtc: false);
      expect(relay.peerConnector, isNull);
      expect(relay.account.peerConnector, isNull);
    });
  });

  test("Android's own system features stay off HarmonyOS and iOS", () {
    expect(androidSystemFeaturesOn('android'), isTrue);
    expect(androidSystemFeaturesOn('ohos'), isFalse);
    expect(androidSystemFeaturesOn('ios'), isFalse);
  });

  test('turning those off on iOS leaves its WebRTC path alone', () {
    expect(webRtcOn('android'), isTrue);
    expect(webRtcOn('ios'), isTrue);
    expect(webRtcOn('ohos'), isFalse);
  });
}
