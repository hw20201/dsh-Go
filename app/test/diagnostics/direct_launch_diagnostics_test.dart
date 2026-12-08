import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/settings/diagnostics_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final host in [const HostRef.ssh('lab'), const HostRef.relay('lab'), const HostRef.direct('lab')]) {
    test('manual diagnostics describe the selected remote route: ${host.kind.name}', () {
      final report = DiagnosticsPage.report(
        host: host,
        settings: const AppSettings(apiKey: 'synthetic-private-key'),
        connection: 'connected',
      );
      expect(report['host'], {'kind': host.kind.name, 'selected': true});
      expect(report['connection'], 'connected');
      expect(report.containsKey('runtime'), isFalse);
      expect(report.toString(), isNot(contains('synthetic-private-key')));
      expect(report['settings'], {'hasApiKey': true, 'themeMode': 'system'});
    });
  }
}
