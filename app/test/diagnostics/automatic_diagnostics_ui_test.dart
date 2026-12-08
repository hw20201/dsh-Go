import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/engine/diagnostics_export_card.dart';
import 'package:dsh_app/ui/settings/diagnostics_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/host_support.dart';
import '../shell/golden_harness.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final os in ['android', 'ios', 'ohos']) {
    testWidgets('$os diagnostics retains exports and IME evidence with platform publication', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 2200);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        goldenApp(
          home: const DiagnosticsPage(),
          brightness: Brightness.light,
          overrides: [
            operatingSystemProvider.overrideWithValue(os),
            activeHostProvider.overrideWith(() => FixedActiveHost(const HostRef.ssh('lab'))),
            hostsProvider.overrideWith(FixedHosts.new),
            activeConnectionProvider.overrideWithValue(const AsyncData(null)),
            settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(appL10n.pluginsCopyDiagnostics), findsOneWidget);
      expect(find.byType(DiagnosticsExportCard), findsOneWidget);
      expect(find.text(appL10n.phoneDiagnosticsShare), findsOneWidget);
      expect(find.text(appL10n.pluginsClient), findsOneWidget);
      expect(find.text(appL10n.commonNotConnected), findsOneWidget);
      expect(find.byType(SystemImeDiagnosticsSection), findsOneWidget);
      expect(find.text(appL10n.diagnosticsForAi), os == 'android' ? findsNothing : findsOneWidget);
      expect(find.text(appL10n.pluginsRuntime), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
