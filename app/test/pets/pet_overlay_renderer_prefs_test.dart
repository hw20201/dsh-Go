import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> loaded(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(petPrefsProvider, (_, _) {});
    await pumpEventQueue();
    expect(container.read(petPrefsProvider).loaded, isTrue);
    return container;
  }

  test('removed room renderer preferences cannot change the chosen pixel pet', () async {
    final c = await loaded({
      'pet.overlay_renderer': 'companion',
      'pet.overlay_framing': '{broken',
      PetPrefsController.keys.pack: 'pink-fish',
    });
    expect(c.read(petPrefsProvider).packId, 'pink-fish');
    expect(c.read(petPrefsProvider).enabled, isTrue);
    await c.read(petPrefsProvider.notifier).setQuiet(true);
    expect(c.read(petPrefsProvider).quiet, isTrue);
    expect(c.read(petPrefsProvider).packId, 'pink-fish');
  });
}
