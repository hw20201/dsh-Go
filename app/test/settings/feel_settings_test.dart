import 'package:dsh_app/feel/feel.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/ui/settings/interface_page.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine_settings/support.dart' as engine;

Finder _tile(SettingSpot spot) => find.byWidgetPredicate((widget) => widget is SettingsSwitchTile && widget.spot == spot);

Switch _switch(WidgetTester tester, SettingSpot spot) =>
    tester.widget<Switch>(find.descendant(of: _tile(spot), matching: find.byType(Switch)));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Feel.debugReset();
  });

  tearDown(Feel.debugReset);

  testWidgets('feedback switches preserve the stream and launch choices while their parent is off', (tester) async {
    await engine.pumpPage(
      tester,
      const InterfacePage(),
      overrides: [...engine.engineOverrides(null), operatingSystemProvider.overrideWithValue('android')],
      height: 2200,
    );

    await tester.tap(_tile(Spots.feelHaptics));
    await engine.settle(tester);
    expect(Feel.prefs.value.haptics, isFalse);
    expect(Feel.prefs.value.streamHaptics, isTrue);
    expect(_switch(tester, Spots.feelStreamHaptics).value, isFalse);
    expect(_switch(tester, Spots.feelStreamHaptics).onChanged, isNull);

    await tester.tap(_tile(Spots.feelHaptics));
    await engine.settle(tester);
    expect(_switch(tester, Spots.feelStreamHaptics).value, isTrue);
    expect(_switch(tester, Spots.feelStreamHaptics).onChanged, isNotNull);

    await tester.tap(_tile(Spots.feelSounds));
    await engine.settle(tester);
    expect(Feel.prefs.value.sounds, isFalse);
    expect(Feel.prefs.value.launchSound, isTrue);
    expect(_switch(tester, Spots.feelLaunchSound).value, isFalse);
    expect(_switch(tester, Spots.feelLaunchSound).onChanged, isNull);

    await tester.tap(_tile(Spots.feelSounds));
    await engine.settle(tester);
    expect(_switch(tester, Spots.feelLaunchSound).value, isTrue);
    expect(_switch(tester, Spots.feelLaunchSound).onChanged, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HarmonyOS keeps haptics and hides unavailable sound controls', (tester) async {
    await engine.pumpPage(
      tester,
      const InterfacePage(),
      overrides: [...engine.engineOverrides(null), operatingSystemProvider.overrideWithValue('ohos')],
      height: 2200,
    );

    expect(_tile(Spots.feelHaptics), findsOneWidget);
    expect(_tile(Spots.feelStreamHaptics), findsOneWidget);
    expect(_tile(Spots.feelSounds), findsNothing);
    expect(_tile(Spots.feelLaunchSound), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
