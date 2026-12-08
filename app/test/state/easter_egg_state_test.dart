import 'dart:convert';

import 'package:dsh_app/state/easter_egg_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('10-knock unlock persists callsign and chimney badge', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    final daytime = DateTime(2026, 12, 7, 14, 30);
    final result = notifier.unlockFromKnocks(now: daytime);
    expect(result.newlyUnlocked, isTrue);
    expect(result.newBadges, [EasterEggBadgeId.chimneyKnocker]);

    final state = container.read(easterEggProvider);
    expect(state.isUnlocked, isTrue);
    expect(state.callsign, hasLength(4));
    expect(state.unlockedBadgeWireIds, ['chimney_knocker']);

    // Persists cleanly across a fresh container (with deterministic daytime clock).
    await Future<void>.delayed(Duration.zero);
    final nextContainer = ProviderContainer(overrides: [easterEggClockProvider.overrideWithValue(() => daytime)]);
    addTearDown(nextContainer.dispose);
    await nextContainer.read(easterEggProvider.notifier).ready;
    final restored = nextContainer.read(easterEggProvider);
    expect(restored.isUnlocked, isTrue);
    expect(restored.callsign, state.callsign);
    expect(restored.unlockedBadgeWireIds, ['chimney_knocker']);
  });

  test('night watch window and pre-unlock chimneys.ai visit credit badges accurately', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    // Tapping chimneys.ai before finding the secret door remembers the visit without unlocking early.
    expect(notifier.markHorizonVisited(now: DateTime(2026, 12, 7, 1, 15)), isFalse);
    expect(container.read(easterEggProvider).isUnlocked, isFalse);

    // Unlocking during 00:00–04:59 lights chimney_knocker + night_watch + horizon_voyager together.
    final lateNight = DateTime(2026, 12, 7, 2, 10);
    final res = notifier.unlockFromKnocks(now: lateNight);
    expect(
      res.newBadges,
      containsAll([EasterEggBadgeId.chimneyKnocker, EasterEggBadgeId.nightWatch, EasterEggBadgeId.horizonVoyager]),
    );
  });

  test('legacy companion fields disappear without losing retained keepsakes', () {
    final before = EasterEggState(
      unlockedAtMs: 123456,
      callsign: 'A12B',
      visitedHorizon: true,
      badges: const {
        EasterEggBadgeId.chimneyKnocker: 123456,
        EasterEggBadgeId.nightWatch: 123460,
        EasterEggBadgeId.horizonVoyager: 123470,
      },
    );
    final legacy = before.toJson()
      ..['pendingCompanionEcho'] = true
      ..['pendingStargazerEcho'] = true;
    (legacy['badges']! as Map<String, int>)['cabin_confidant'] = 123480;
    final restored = EasterEggState.fromJsonString(jsonEncode(legacy));
    expect(restored.unlockedAtMs, before.unlockedAtMs);
    expect(restored.callsign, before.callsign);
    expect(restored.visitedHorizon, isTrue);
    expect(restored.badges, before.badges);
    expect(restored.toJson(), before.toJson());
  });

  test('corrupt persisted JSON falls back safely to locked empty state', () async {
    SharedPreferences.setMockInitialValues({easterEggStorageKey: '{not-valid-json'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(easterEggProvider.notifier).ready;
    expect(container.read(easterEggProvider).isUnlocked, isFalse);
    expect(container.read(easterEggProvider).unlockedCount, 0);
  });

  test('verified Stargazer medal engraves GitHub handle and persists', () async {
    final now = DateTime.utc(2026, 12, 7, 10, 0);
    final starredAt = DateTime.utc(2026, 11, 20, 8, 30).millisecondsSinceEpoch;
    final container = ProviderContainer(overrides: [easterEggClockProvider.overrideWithValue(() => now)]);
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    expect(
      notifier.recordVerifiedStargazer(githubId: 7788, login: 'star-captain', starredAtMs: starredAt, now: now),
      isTrue,
    );
    final state = container.read(easterEggProvider);
    expect(state.isStargazer, isTrue);
    expect(state.stargazer!.login, 'star-captain');
    expect(state.stargazer!.starredAtMs, starredAt);
    expect(state.hasBadge(EasterEggBadgeId.stargazer), isTrue);

    await Future<void>.delayed(Duration.zero);
    final next = ProviderContainer(overrides: [easterEggClockProvider.overrideWithValue(() => now)]);
    addTearDown(next.dispose);
    await next.read(easterEggProvider.notifier).ready;
    final restored = next.read(easterEggProvider);
    expect(restored.isStargazer, isTrue);
    expect(restored.stargazer!.login, 'star-captain');
    expect(restored.stargazer!.starredAtMs, starredAt);
  });
}
