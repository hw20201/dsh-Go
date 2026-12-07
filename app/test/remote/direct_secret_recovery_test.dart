import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/direct_host_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../shell/golden_harness.dart';

const _host = DirectHostConfig(
  id: 'direct-secret-recovery',
  name: 'Saved direct host',
  baseUri: 'https://example.invalid/dsh',
  basicAuthUser: 'user',
);
const _token = 'synthetic-saved-token';
const _password = 'synthetic-saved-password';

class _Secrets extends MemorySecretStore {
  _Secrets()
    : super({DirectSecrets.tokenKey(_host.id): _token, DirectSecrets.basicAuthPasswordKey(_host.id): _password});

  final gate = Completer<void>();
  bool failRead = false;
  int mutations = 0;

  @override
  Future<String?> read(String key) async {
    await gate.future;
    if (failRead && key == DirectSecrets.basicAuthPasswordKey(_host.id)) {
      throw PlatformException(code: 'secrets_io', message: 'synthetic credential read failure');
    }
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    mutations++;
    await super.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    mutations++;
    await super.delete(key);
  }
}

class _Preferences extends InMemorySharedPreferencesStore {
  _Preferences()
    : super.withData({
        'flutter.${HostsController.directPrefsKey}': jsonEncode([_host.toJson()]),
      });
  bool refuseWrite = false;
  int writes = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.${HostsController.directPrefsKey}') {
      writes++;
      if (refuseWrite) return false;
    }
    return super.setValue(valueType, key, value);
  }
}

Future<void> _open(WidgetTester tester, _Secrets secrets, {_Preferences? preferences}) async {
  usePhoneSurface(tester);
  final previous = SharedPreferencesStorePlatform.instance;
  SharedPreferences.resetStatic();
  SharedPreferencesStorePlatform.instance = preferences ?? _Preferences();
  addTearDown(() {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = previous;
  });
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      overrides: [secretStoreProvider.overrideWithValue(secrets)],
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () =>
                Navigator.of(context)
                    .push<void>(MaterialPageRoute(builder: (_) => const DirectHostFormPage(existing: _host))),
            child: const Text('Edit direct host'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Edit direct host'));
  await tester.pumpAndSettle();
}

Finder get _secretFields => find.byWidgetPredicate((widget) => widget is TextField && widget.obscureText);
Finder get _save => find.widgetWithText(FilledButton, appL10n.commonSave);
Finder get _test => find.widgetWithText(FilledButton, appL10n.remoteTestConnection);

Future<void> _retry(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  final retry = find.widgetWithText(TextButton, appL10n.commonRetry);
  await Scrollable.ensureVisible(tester.element(retry), alignment: 0.3);
  await tester.pumpAndSettle();
  await tester.tap(retry);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('failed direct credential reads block save and test until a successful retry', (tester) async {
    final secrets = _Secrets()..failRead = true;
    secrets.gate.complete();
    await _open(tester, secrets);
    expect(find.textContaining('synthetic credential read failure'), findsOneWidget);
    expect(tester.widget<FilledButton>(_save).onPressed, isNull);
    expect(tester.widget<FilledButton>(_test).onPressed, isNull);
    expect(secrets.mutations, 0);

    await tester.enterText(find.widgetWithText(TextField, _host.name), 'Renamed direct host');
    secrets.failRead = false;
    await _retry(tester);
    expect(find.textContaining('synthetic credential read failure'), findsNothing);
    expect(tester.widget<FilledButton>(_save).onPressed, isNotNull);
    await tester.ensureVisible(_save);
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(find.byType(DirectHostFormPage), findsNothing);
    expect(secrets.values[DirectSecrets.tokenKey(_host.id)], _token);
    expect(secrets.values[DirectSecrets.basicAuthPasswordKey(_host.id)], _password);
    expect(tester.takeException(), isNull);
  });

  testWidgets('secret edits before and after a read failure survive the retry', (tester) async {
    final secrets = _Secrets()..failRead = true;
    await _open(tester, secrets);
    await tester.enterText(_secretFields.first, 'synthetic-new-token');
    secrets.gate.complete();
    await tester.pumpAndSettle();
    await tester.ensureVisible(_secretFields.last);
    await tester.pumpAndSettle();
    await tester.enterText(_secretFields.last, 'synthetic-new-password');
    secrets.failRead = false;
    await _retry(tester);
    expect(tester.widget<TextField>(_secretFields.first).controller!.text, 'synthetic-new-token');
    expect(tester.widget<TextField>(_secretFields.last).controller!.text, 'synthetic-new-password');
    await tester.ensureVisible(_save);
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(secrets.values[DirectSecrets.tokenKey(_host.id)], 'synthetic-new-token');
    expect(secrets.values[DirectSecrets.basicAuthPasswordKey(_host.id)], 'synthetic-new-password');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed direct host removal leaves the form open with an error', (tester) async {
    final preferences = _Preferences()..refuseWrite = true;
    final secrets = _Secrets();
    secrets.gate.complete();
    await _open(tester, secrets, preferences: preferences);
    final remove = find.widgetWithText(TextButton, appL10n.remoteDeleteHost);
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, appL10n.commonDelete));
    await tester.pumpAndSettle();
    expect(find.byType(DirectHostFormPage), findsOneWidget);
    expect(find.text(appL10n.featuresDeleteFailed), findsOneWidget);
    expect(preferences.writes, 1);
    final persisted = await preferences.getAll();
    expect(jsonDecode(persisted['flutter.${HostsController.directPrefsKey}']! as String), hasLength(1));
    preferences.refuseWrite = false;
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, appL10n.commonDelete));
    await tester.pumpAndSettle();
    expect(preferences.writes, 2);
    expect(find.byType(DirectHostFormPage), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
