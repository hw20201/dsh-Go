// After the walk, what was picked is switched on as far as the phone
// allows: 访问手机文件 only with the files reachable, 手机操控's switch (its
// disclosure was accepted on the pick), the pet only once it can be drawn.
// An engine already on its way restarts once, so its start has them.

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/overlay/fake_overlay_native.dart';
import '../shell/golden_harness.dart';
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeOverlayNative pet;

  Future<ProviderContainer> container({LocalRuntimeController Function()? engine, bool phoneOn = false}) async {
    SharedPreferences.setMockInitialValues({});
    pet = FakeOverlayNative(permission: 'granted')..install();
    final c = ProviderContainer(
      overrides: [
        localRuntimeProvider.overrideWith(
          engine ??
              () => FakeRuntime(
                const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
              ),
        ),
        accessDriverProvider.overrideWithValue(FakeAccessDriver(offPhone)),
      ],
    );
    addTearDown(c.dispose);
    c.read(accessSetupProvider);
    c.read(petOverlayProvider);
    await Future<void>.delayed(Duration.zero);
    return c;
  }

  test('the selected pet overlay starts only with its granted permission', () async {
    final c = await container();
    await c.read(accessSetupProvider.notifier).choose({AccessFeature.pet});
    await c.read(accessSetupProvider.notifier).apply(readingsWith(offPhone, overlay: true));
    expect(pet.calls.where((m) => m.method == 'setEnabled').single.arguments, {'enabled': true});
    // Nothing opened behind the person's back.
    expect(pet.methods, isNot(contains('requestPermission')));
  });

  test('a permission still off leaves the overlay off', () async {
    final c = await container();
    await c.read(accessSetupProvider.notifier).choose({AccessFeature.pet});
    await c.read(accessSetupProvider.notifier).apply(offPhone);
    expect(pet.methods, isNot(contains('setEnabled')));
  });

  test('what wasn\'t picked is left alone', () async {
    final c = await container();
    await c.read(accessSetupProvider.notifier).choose({AccessFeature.voice});
    await c.read(accessSetupProvider.notifier).apply(readingsWith(offPhone, overlay: true));
    expect(pet.methods, isNot(contains('setEnabled')));
  });
}
