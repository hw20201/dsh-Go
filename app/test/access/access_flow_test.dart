// First run's 「想让 DSH Go 帮你做哪些事」 end to end with a fake phone: the
// pick (and what picking asks first), the walk (dialogs answer at once,
// pages on coming back, a maker's switch on the person's word, the
// restricted-settings steps), the summary, a walk resumed after the app was
// killed, and 设置 › 系统权限.

import 'dart:convert';

import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/ui/access/access_walk.dart';
import 'package:dsh_app/ui/onboarding/access_step.dart';
import 'package:dsh_app/ui/settings/system_access_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

const _primary = ValueKey('access-primary');

Future<void> _frames(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget home,
  FakeAccessDriver driver, {
  List<Override> overrides = const [],
}) async {
  usePhoneSurface(tester);
  await tester.pumpWidget(
    goldenApp(home: home, brightness: Brightness.light, overrides: [...accessOverrides(driver), ...overrides]),
  );
  await _frames(tester);
  return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
}

String _primaryLabel(WidgetTester tester) => (tester.widget<FilledButton>(find.byKey(_primary)).child! as Text).data!;

Future<void> _tapPrimary(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(_primary));
  await tester.tap(find.byKey(_primary));
  await _frames(tester);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.tap(find.text(text).last);
  await _frames(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the pick', () {
    testWidgets('nothing picked to begin with; 跳过 goes on and writes nothing', (tester) async {
      var done = 0;
      await _pump(tester, AccessStepPage(onDone: () => done++), FakeAccessDriver(offPhone));
      expect(find.text('想让 DSH Go 帮你做哪些事'), findsOneWidget);
      for (final name in ['桌宠与悬浮窗', '后台持续运行', '语音输入', '回复提醒']) {
        expect(find.text(name), findsOneWidget);
        expect(tester.getSemantics(find.text(name)), isSemantics(isChecked: false, hasCheckedState: true));
      }
      expect(tester.widget<FilledButton>(find.byKey(_primary)).onPressed, isNull);

      await _tapText(tester, '跳过');
      expect(done, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('onboarding_wants_voice'), isFalse);
      expect(prefs.containsKey(AccessSetupController.prefsKey), isFalse);
    });

    for (final metered in [false, true]) {
      testWidgets('voice asks for microphone permission without local downloads (metered: $metered)', (tester) async {
        await _pump(tester, AccessStepPage(onDone: () {}), FakeAccessDriver(readingsWith(offPhone, metered: metered)));
        expect(find.text('需要麦克风权限'), findsOneWidget);
        expect(find.text('离线识别，需下载约 241 MB 语音模型'), findsNothing);
        expect(find.text('当前是移动数据，下载会消耗流量'), findsNothing);
      });
    }
  });

  group('the walk', () {
    testWidgets('voice and background on vivo: dialog, page, retry, a maker\'s switch, a skip, the summary', (
      tester,
    ) async {
      var batteryAsks = 0;
      final driver = FakeAccessDriver(
        offPhone,
        answer: (item, r) => switch (item) {
          AccessItem.mic => readingsWith(r, mic: true),
          AccessItem.notifications => readingsWith(r, notifications: true),
          // Dismissed the first time, allowed the second.
          AccessItem.battery => readingsWith(r, battery: ++batteryAsks > 1),
          _ => r,
        },
      );
      var done = 0;
      final c = await _pump(tester, AccessStepPage(onDone: () => done++), driver);
      await _tapText(tester, '语音输入');
      await _tapText(tester, '后台持续运行');
      await _tapPrimary(tester);

      // 1 / 5: the microphone's dialog answers when the call returns.
      expect(find.text('允许使用麦克风'), findsOneWidget);
      expect(find.text('1 / 5'), findsOneWidget);
      expect(find.text('语音输入要用到'), findsOneWidget);
      expect(_primaryLabel(tester), '去开启');
      await _tapPrimary(tester);
      expect(driver.opened, ['mic']);

      // 2 / 5: notifications' page; on when the person comes back with it on.
      expect(find.text('允许通知'), findsOneWidget);
      expect(find.text('2 / 5'), findsOneWidget);
      await _tapPrimary(tester);
      expect(find.text('允许通知'), findsOneWidget);
      await awayAndBack(tester);
      expect(driver.opened, ['mic', 'notifications']);

      // 3 / 5: dismissed: 还没开启, 重试 asks again.
      expect(find.text('允许在后台运行'), findsOneWidget);
      await _tapPrimary(tester);
      expect(find.text('还没开启'), findsOneWidget);
      expect(_primaryLabel(tester), '重试');
      await _tapPrimary(tester);
      expect(driver.opened.last, 'battery+');

      // 4 / 5: vivo's own switch, with where it lives; the person's word for it.
      expect(find.text('允许后台高耗电'), findsOneWidget);
      expect(find.text('位置：电池 › 后台耗电管理 › DSH Go'), findsOneWidget);
      expect(_primaryLabel(tester), '去设置');
      await _tapPrimary(tester);
      await awayAndBack(tester);
      expect(driver.opened.last, 'vendorBackground');
      expect(find.text('在那一页打开了吗？'), findsOneWidget);
      expect(_primaryLabel(tester), '设好了');
      expect(find.text('再去一次'), findsOneWidget);
      await _tapPrimary(tester);
      expect(c.read(accessVisitedProvider), {AccessItem.vendorBackground});

      // 5 / 5: skipped.
      expect(find.text('允许自启动'), findsOneWidget);
      expect(find.text('5 / 5'), findsOneWidget);
      await _tapText(tester, '跳过');
      expect(c.read(accessSetupProvider).skipped, {AccessItem.autostart});

      // Where everything ended up, and what voice does next.
      expect(find.text('还有 1 项没开'), findsOneWidget);
      expect(find.text('随时可在「设置 › 维护与帮助 › 系统权限」补开'), findsOneWidget);
      for (final (title, state) in [
        ('允许使用麦克风', '已开启'),
        ('允许通知', '已开启'),
        ('允许在后台运行', '已开启'),
        ('允许后台高耗电', '已去设置'),
        ('允许自启动', '去设置'),
      ]) {
        expect(
          find.descendant(
            of: find.ancestor(of: find.text(title), matching: find.byType(InkWell)),
            matching: find.text(state),
          ),
          findsOneWidget,
          reason: title,
        );
      }
      expect(find.byKey(const ValueKey('access-voice')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('access-summary-done')));
      await _frames(tester);
      expect(done, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('onboarding_wants_voice'), isFalse);
      expect(prefs.containsKey(AccessSetupController.prefsKey), isFalse);
      expect(prefs.getStringList(AccessVisitedController.prefsKey), ['vendorBackground']);
    });

    testWidgets('killed in system settings: back on the same walk, past what was done and skipped', (tester) async {
      SharedPreferences.setMockInitialValues({
        AccessSetupController.prefsKey: jsonEncode({
          'features': ['voice', 'alerts'],
          'skipped': ['mic'],
        }),
      });
      await _pump(tester, AccessStepPage(onDone: () {}), FakeAccessDriver(offPhone));
      expect(find.byType(AccessWalk), findsOneWidget);
      expect(find.text('允许通知'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
    });

    testWidgets('everything already on: straight to the summary', (tester) async {
      final on = readingsWith(offPhone, mic: true);
      await _pump(tester, AccessStepPage(onDone: () {}), FakeAccessDriver(on));
      await _tapText(tester, '语音输入');
      await _tapPrimary(tester);
      expect(find.text('都开好了'), findsOneWidget);
    });
  });

  group('设置 › 系统权限', () {
    testWidgets('by feature, each item\'s state; a row opens its step, which closes once on', (tester) async {
      SharedPreferences.setMockInitialValues({
        AccessVisitedController.prefsKey: ['autostart'],
      });
      final driver = FakeAccessDriver(
        readingsWith(offPhone, notifications: true),
        answer: (item, r) => item == AccessItem.mic ? readingsWith(r, mic: true) : r,
      );
      await _pump(tester, const SystemAccessPage(), driver);
      expect(find.text('系统权限'), findsWidgets);
      final list = find.byType(Scrollable).first;
      for (final feature in accessFeaturesFor('android')) {
        final section = find.byKey(ValueKey('access-section-${feature.name}'));
        await tester.scrollUntilVisible(section, 120, scrollable: list);
        expect(section, findsOneWidget, reason: feature.name);
      }
      for (final (feature, title) in [
        (AccessFeature.pet, '桌宠与悬浮窗'),
        (AccessFeature.background, '后台持续运行'),
        (AccessFeature.voice, '语音输入'),
        (AccessFeature.alerts, '回复提醒'),
      ]) {
        await tester.scrollUntilVisible(find.byKey(ValueKey('access-section-${feature.name}')), -120, scrollable: list);
        expect(
          find.descendant(of: find.byKey(ValueKey('access-section-${feature.name}')), matching: find.text(title)),
          findsOneWidget,
          reason: title,
        );
      }
      // 通知 under both features that need it, one state.
      for (final feature in [AccessFeature.alerts, AccessFeature.background]) {
        final section = find.byKey(ValueKey('access-section-${feature.name}'));
        await tester.scrollUntilVisible(section, -120, scrollable: list);
        expect(
          find.descendant(
            of: find.descendant(of: section, matching: find.byKey(const ValueKey('access-item-notifications'))),
            matching: find.text('已开启'),
          ),
          findsOneWidget,
        );
      }
      await tester.scrollUntilVisible(find.byKey(const ValueKey('access-item-autostart')), -120, scrollable: list);
      expect(find.byKey(const ValueKey('access-item-autostart')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const ValueKey('access-item-autostart')), matching: find.text('已去设置')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(find.byKey(const ValueKey('access-item-mic')), 120, scrollable: list);
      await _tapText(tester, '允许使用麦克风');
      expect(find.byType(AccessWalk), findsOneWidget);
      await _tapPrimary(tester);
      await _frames(tester);
      expect(find.byType(AccessWalk), findsNothing);
      expect(
        find.descendant(of: find.byKey(const ValueKey('access-item-mic')), matching: find.text('已开启')),
        findsOneWidget,
      );

      // A switch already visited opens again rather than closing at once.
      await tester.scrollUntilVisible(find.byKey(const ValueKey('access-item-autostart')), -120, scrollable: list);
      await tester.tap(find.byKey(const ValueKey('access-item-autostart')));
      await _frames(tester);
      expect(find.byType(AccessWalk), findsOneWidget);
      expect(_primaryLabel(tester), '去设置');
    });
  });
}
