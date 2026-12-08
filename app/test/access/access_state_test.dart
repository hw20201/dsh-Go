// What each feature needs on each maker's phone, the walk's order, the
// states, the restricted-settings steps, and what first run keeps.

import 'package:dsh_app/state/access_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

const _i = AccessItem.values;

void main() {
  group('the makers\' switches', () {
    test('vivo and Xiaomi: background, auto-start and pop-ups; one page for the others', () {
      for (final v in ['vivo', 'xiaomi']) {
        expect(vendorSwitches[v], [AccessItem.vendorBackground, AccessItem.autostart], reason: v);
      }
      for (final v in ['huawei', 'honor', 'oppo']) {
        expect(vendorSwitches[v], [AccessItem.vendorBackground], reason: v);
      }
      expect(vendorSwitches['samsung'], isNull);
      expect(vendorSwitches.keys, unorderedEquals(['vivo', 'xiaomi', 'huawei', 'honor', 'oppo']));
    });

    test('only the makers\' switches go to the native side, by its names', () {
      expect([for (final i in _i) ?i.vendorWire], ['background', 'autostart']);
      expect(
        [
          for (final i in _i)
            if (i.dialogOn('android')) i,
        ],
        [AccessItem.mic, AccessItem.battery],
      );
    });
  });

  group('feature → items', () {
    test('on vivo', () {
      expect(accessItemsFor(AccessFeature.pet, 'vivo'), [AccessItem.overlay]);
      expect(accessItemsFor(AccessFeature.background, 'vivo'), [
        AccessItem.notifications,
        AccessItem.battery,
        AccessItem.vendorBackground,
        AccessItem.autostart,
      ]);
      expect(accessItemsFor(AccessFeature.voice, 'vivo'), [AccessItem.mic]);
    });

    test('on stock Android nothing of a maker\'s', () {
      expect(accessItemsFor(AccessFeature.background, null), [AccessItem.notifications, AccessItem.battery]);
      expect(accessItemsFor(AccessFeature.background, 'huawei'), [
        AccessItem.notifications,
        AccessItem.battery,
        AccessItem.vendorBackground,
      ]);
    });

    test('the walk takes each item once: dialogs, pages, the makers\' pages, the window last', () {
      expect(accessWalk(AccessFeature.values, 'vivo'), _i);
      expect(accessWalk({AccessFeature.alerts, AccessFeature.background}, 'xiaomi'), [
        AccessItem.notifications,
        AccessItem.battery,
        AccessItem.vendorBackground,
        AccessItem.autostart,
      ]);
      expect(accessWalk({AccessFeature.pet, AccessFeature.alerts}, null), [
        AccessItem.notifications,
        AccessItem.overlay,
      ]);
      expect(accessWalk(const [], 'vivo'), isEmpty);
    });
  });

  group('states', () {
    test('read from the phone; null when it can\'t tell', () {
      expect(accessStateOf(AccessItem.mic, readingsWith(offPhone, mic: true), const {}), AccessState.on);
      expect(accessStateOf(AccessItem.overlay, offPhone, const {}), AccessState.off);
      expect(accessStateOf(AccessItem.notifications, const AccessReadings(), const {}), isNull);
    });

    test('a maker\'s switch is never on: visited once the person says so', () {
      expect(accessStateOf(AccessItem.autostart, offPhone, const {}), AccessState.unknown);
      expect(accessStateOf(AccessItem.autostart, offPhone, {AccessItem.autostart}), AccessState.visited);
      // Even without the native side: what the person said is what there is.
      expect(accessStateOf(AccessItem.vendorBackground, const AccessReadings(), const {}), AccessState.unknown);
      expect(AccessState.visited.settled, isTrue);
      expect(AccessState.unknown.settled, isFalse);
      expect(AccessState.off.settled, isFalse);
    });
  });

  group('first run keeps', () {
    Future<ProviderContainer> container() async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(accessSetupProvider);
      c.read(accessVisitedProvider);
      await Future<void>.delayed(Duration.zero);
      return c;
    }

    test('the picks and skips, without local model download consent', () async {
      SharedPreferences.setMockInitialValues({});
      var c = await container();
      expect(c.read(accessSetupProvider).loaded, isTrue);
      expect(c.read(accessSetupProvider).features, isNull);

      await c.read(accessSetupProvider.notifier).choose({AccessFeature.voice, AccessFeature.alerts});
      await c.read(accessSetupProvider.notifier).skip(AccessItem.notifications);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('onboarding_wants_voice'), isFalse);

      // A new launch finds the same walk.
      c = await container();
      expect(c.read(accessSetupProvider).features, {AccessFeature.voice, AccessFeature.alerts});
      expect(c.read(accessSetupProvider).skipped, {AccessItem.notifications});

      await c.read(accessSetupProvider.notifier).choose({AccessFeature.pet});
      expect(prefs.containsKey('onboarding_wants_voice'), isFalse);

      await c.read(accessSetupProvider.notifier).clear();
      expect(prefs.getString(AccessSetupController.prefsKey), isNull);
      // Permission choices never authorize a local engine model download.
      expect(prefs.containsKey('onboarding_wants_voice'), isFalse);
    });

    test('nothing about voice while the page was never confirmed', () async {
      SharedPreferences.setMockInitialValues({});
      final c = await container();
      await c.read(accessSetupProvider.notifier).clear();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('onboarding_wants_voice'), isFalse);
    });

    test('the makers\' switches the person said are set', () async {
      SharedPreferences.setMockInitialValues({});
      var c = await container();
      await c.read(accessVisitedProvider.notifier).mark(AccessItem.autostart);
      c = await container();
      expect(c.read(accessVisitedProvider), {AccessItem.autostart});
    });
  });
}
