import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/settings/personalization_page.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('personalization retains host presets and has no local file or restart controls', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(goldenApp(home: const PersonalizationPage(), brightness: Brightness.light));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SettingsTile, appL10n.featuresAgentPresets), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-prefs-input')), findsNothing);
    expect(find.text('可视化回复'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
