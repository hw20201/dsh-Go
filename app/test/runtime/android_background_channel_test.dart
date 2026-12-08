import 'dart:async';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const engine = MethodChannel('dsh/runtime');
  const background = MethodChannel('dsh/background');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final engineCalls = <MethodCall>[];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    engineCalls.clear();
    messenger.setMockMethodCallHandler(engine, (call) async {
      engineCalls.add(call);
      throw PlatformException(code: 'unexpected_engine_call');
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(background, null);
    messenger.setMockMethodCallHandler(engine, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('Android requests and observes system battery state without a local engine', () async {
    final bridge = RuntimeBridge();
    final request = Completer<bool>();
    var exempt = false;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(background, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'batteryExempt' => exempt,
        'requestBatteryExempt' => request.future,
        _ => throw PlatformException(code: 'unexpected_method'),
      };
    });

    expect(bridge.supportsLocalRuntime, isFalse);
    expect(await bridge.batteryExempt(), isFalse);
    var completed = false;
    final pending = bridge.requestBatteryExempt().then((value) {
      completed = true;
      return value;
    });
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    request.complete(false);
    expect(await pending, isFalse);
    expect(await bridge.batteryExempt(), isFalse);
    exempt = true;
    expect(await bridge.batteryExempt(), isTrue);
    await expectLater(bridge.install(), throwsA(isA<MissingPluginException>()));
    expect(engineCalls, isEmpty);
    expect(calls, ['batteryExempt', 'requestBatteryExempt', 'batteryExempt', 'batteryExempt']);
  });

  test('Android vendor pages and metering use the independent native channel', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(background, (call) async {
      calls.add(call);
      return switch (call.method) {
        'backgroundSettings' => {'vendor': 'vivo', 'label': 'DSH'},
        'openBackgroundSettings' || 'openVendorSettings' => 'vivo',
        'networkMetered' => false,
        _ => throw PlatformException(code: 'unexpected_method'),
      };
    });
    final bridge = RuntimeBridge();
    final info = await bridge.backgroundSettings();
    expect(info?.vendor, 'vivo');
    expect(info?.label, 'DSH');
    expect(await bridge.openBackgroundSettings(), 'vivo');
    expect(await bridge.openVendorSettings('autostart'), 'vivo');
    expect(await bridge.networkMetered(), isFalse);
    expect(calls.map((call) => call.method), [
      'backgroundSettings',
      'openBackgroundSettings',
      'openVendorSettings',
      'networkMetered',
    ]);
    expect(calls[2].arguments, {'switch': 'autostart'});
    expect(engineCalls, isEmpty);
  });

  test('Android preference and settings acceptance do not fabricate resource activity', () async {
    var locationEnabled = false;
    messenger.setMockMethodCallHandler(background, (call) async {
      switch (call.method) {
        case 'setBackgroundProtection':
          expect(call.arguments, {'locationEnabled': true});
          locationEnabled = true;
        case 'backgroundProtection':
          break;
        case 'openBackgroundProtectionSettings':
          return true;
        default:
          throw PlatformException(code: 'unexpected_method');
      }
      return {
        'supported': true,
        'audioEnabled': true,
        'locationEnabled': locationEnabled,
        'audioActive': false,
        'locationActive': false,
        'locationAuthorization': 'authorizedWhenInUse',
      };
    });
    final bridge = RuntimeBridge();
    final changed = (await bridge.setBackgroundProtection(locationEnabled: true))!;
    expect(changed.locationEnabled, isTrue);
    expect(changed.locationActive, isFalse);
    expect(changed.audioActive, isFalse);
    expect(await bridge.openBackgroundProtectionSettings(), isTrue);
    final status = (await bridge.backgroundProtection())!;
    expect(status.locationAuthorization, 'authorizedWhenInUse');
    expect(status.locationActive, isFalse);
    expect(engineCalls, isEmpty);
  });

  test('missing background registration stays unsupported and native errors propagate', () async {
    final bridge = RuntimeBridge();
    expect(await bridge.batteryExempt(), isNull);
    expect(await bridge.requestBatteryExempt(), isNull);
    expect(await bridge.backgroundProtection(), isNull);
    expect(await bridge.backgroundSettings(), isNull);
    expect(await bridge.openBackgroundSettings(), isNull);
    expect(await bridge.openVendorSettings('background'), isNull);
    expect(await bridge.openBackgroundProtectionSettings(), isFalse);
    expect(await bridge.networkMetered(), isNull);
    messenger.setMockMethodCallHandler(background, (call) async {
      throw PlatformException(code: 'background_unavailable');
    });
    await expectLater(bridge.requestBatteryExempt(), throwsA(isA<PlatformException>()));
    await expectLater(bridge.backgroundProtection(), throwsA(isA<PlatformException>()));
    expect(engineCalls, isEmpty);
  });
}
