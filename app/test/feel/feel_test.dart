import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dsh_app/feel/feel.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('dsh/feel');
  late List<String> flutter;
  late List<String> native;

  setUp(() {
    flutter = [];
    native = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') flutter.add('${call.arguments}');
      return null;
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      native.add(switch (call.method) {
        'patterns' => 'patterns ${(call.arguments as Map).keys.join(',')}',
        _ => '${call.method} ${call.arguments}',
      });
      return call.method == 'probe' ? {'haptics': true} : null;
    });
  });

  tearDown(() {
    Feel.debugReset();
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test("without dsh/feel each haptic is the nearest of Flutter's own", () async {
    Feel.debugReset();
    Feel.tick();
    Feel.tap();
    // Three beats: the strongest, once (the rhythm would need timers outliving the test).
    Feel.moment(Haptic.error);
    await pumpEventQueue();
    expect(flutter, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.heavyImpact',
    ]);
    expect(native, isEmpty);
  });

  test('dsh/feel gets every pattern at startup, then plays them by name', () async {
    SharedPreferences.setMockInitialValues({});
    Feel.debugReset();
    await Feel.load();
    Feel.toggle(true);
    Feel.toggle(false);
    await pumpEventQueue();
    expect(native, ['probe null', 'patterns ${Haptic.values.map((h) => h.name).join(',')}', 'haptic on', 'haptic off']);
  });

  test('haptics honor their setting and remain quiet in the background', () async {
    Feel.debugReset(native: true);
    Feel.moment(Haptic.question);
    Feel.prefs.value = const FeelPrefs(haptics: false);
    Feel.moment(Haptic.approval);
    Feel.prefs.value = const FeelPrefs();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    Feel.moment(Haptic.error);
    await pumpEventQueue();
    expect(native, ['haptic question']);
  });

  test('a long press, a thud, a switch, a tick and a tap keep their haptic names', () async {
    Feel.debugReset(native: true);
    Feel.press();
    Feel.thud();
    Feel.toggle(true);
    Feel.toggle(false);
    Feel.tick();
    Feel.tap();
    await pumpEventQueue();
    expect(native, [
      'haptic press',
      'haptic thud',
      'haptic on',
      'haptic off',
      'haptic tick',
      'haptic tap',
    ]);
  });

  test('the launch haptic respects the haptics setting', () async {
    Feel.debugReset(native: true);
    await Feel.launch();
    Feel.prefs.value = const FeelPrefs(haptics: false);
    await Feel.launch();
    await pumpEventQueue();
    expect(native, ['haptic launch']);
  });

  test('a skipped launch stops its haptic and retires one not started yet', () async {
    Feel.debugReset(native: true);
    final waiting = Feel.launch();
    Feel.hush(Haptic.launch);
    await waiting;
    await Feel.launch();
    Feel.hush(Haptic.launch);
    await pumpEventQueue();
    expect(native, ['stop launch', 'haptic launch', 'stop launch']);
  });

  testWidgets('HarmonyOS times the beats, and a hushed launch leaves none to come', (tester) async {
    Feel.debugReset();
    Feel.debugTimedBeats = true;
    unawaited(Feel.launch());
    await tester.pump(const Duration(milliseconds: 2400));
    // Into the water, out of it, the landing, the bead; the swells are nothing Flutter's own can play.
    expect(flutter, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.selectionClick',
    ]);
    flutter.clear();
    unawaited(Feel.launch());
    await tester.pump(const Duration(milliseconds: 100));
    Feel.hush(Haptic.launch);
    await tester.pump(const Duration(milliseconds: 2400));
    expect(flutter, isEmpty);
  });

  group('HarmonyOS pending haptics', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      Feel.debugReset();
      Feel.debugTimedBeats = true;
      messenger.setMockMethodCallHandler(channel, null);
      await Feel.load();
    });

    void hide() {
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        binding.handleAppLifecycleStateChanged(state);
      }
    }

    void resume() {
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        binding.handleAppLifecycleStateChanged(state);
      }
    }

    for (final resumeEarly in [false, true]) {
      testWidgets('a hidden launch leaves no pending beats (resume early: $resumeEarly)', (tester) async {
        await Feel.launch();
        await tester.pump(const Duration(milliseconds: 100));
        hide();
        if (resumeEarly) resume();
        await tester.pump(const Duration(milliseconds: 2400));
        if (!resumeEarly) resume();
        expect(flutter, isEmpty);
        Feel.tap();
        await tester.pump();
        expect(flutter, ['HapticFeedbackType.lightImpact']);
      });
    }

    testWidgets('leaving after the first error beat cancels the rest', (tester) async {
      Feel.haptic(Haptic.error);
      await tester.pump(const Duration(milliseconds: 25));
      expect(flutter, ['HapticFeedbackType.heavyImpact']);
      hide();
      await tester.pump(const Duration(milliseconds: 200));
      resume();
      expect(flutter, ['HapticFeedbackType.heavyImpact']);
    });

    testWidgets('turning haptics off and on retires the previous beats', (tester) async {
      Feel.haptic(Haptic.error);
      await tester.pump(const Duration(milliseconds: 25));
      await Feel.set(Feel.prefs.value.copyWith(haptics: false));
      await Feel.set(Feel.prefs.value.copyWith(haptics: true));
      await tester.pump(const Duration(milliseconds: 200));
      Feel.tick();
      await tester.pump();
      expect(flutter, ['HapticFeedbackType.heavyImpact', 'HapticFeedbackType.selectionClick']);
    });
  });

  test('stored haptic choices survive an upgrade with obsolete sound preferences', () async {
    SharedPreferences.setMockInitialValues({
      'feel.haptics': false,
      'feel.stream_haptics': false,
      'feel.sounds': true,
      'feel.launch_sound': true,
    });
    Feel.debugReset();
    await Feel.load();
    await Feel.launch();
    Feel.press();
    expect(Feel.prefs.value.haptics, isFalse);
    expect(Feel.prefs.value.streamHaptics, isFalse);
    expect(native, ['probe null', 'patterns ${Haptic.values.map((h) => h.name).join(',')}']);
    await Feel.set(Feel.prefs.value.copyWith(haptics: true));
    Feel.tap();
    await pumpEventQueue();
    final stored = await SharedPreferences.getInstance();
    expect(stored.getBool('feel.haptics'), isTrue);
    expect(stored.getBool('feel.stream_haptics'), isFalse);
    expect(native.last, 'haptic tap');
  });

  test('leaving the front retires native pending haptics', () async {
    SharedPreferences.setMockInitialValues({});
    Feel.debugReset();
    await Feel.load();
    addTearDown(() {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(native, isNot(contains('stopPending null')));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await pumpEventQueue();
    expect(native, contains('stopPending null'));
  });

  test('a reply\'s texture: at most every streamGap, a paragraph sooner, nothing when off', () async {
    Feel.debugReset(native: true);
    var now = DateTime(2026);
    withClock(Clock(() => now), () {
      Feel.stream();
      now = now.add(const Duration(milliseconds: 40));
      Feel.stream(StreamBeat.code);
      now = now.add(const Duration(milliseconds: 10));
      Feel.stream(StreamBeat.paragraph);
      now = now.add(Feel.streamGap);
      Feel.tool();
      now = now.add(Feel.streamGap);
      Feel.tool(ok: false);
      Feel.prefs.value = const FeelPrefs(streamHaptics: false);
      now = now.add(Feel.streamGap);
      Feel.stream();
    });
    await pumpEventQueue();
    expect(native, ['haptic stream', 'haptic streamBreak', 'haptic toolStart', 'haptic toolFail']);
  });

  group('a streaming reply, piece by piece', () {
    /// The beat of each piece as it arrives.
    List<StreamBeat?> felt(List<String> pieces) {
      final texture = StreamTexture();
      var text = '';
      return [for (final piece in pieces) texture.next(text += piece)];
    }

    const words = StreamBeat.words;
    const paragraph = StreamBeat.paragraph;
    const code = StreamBeat.code;

    test('the first piece is not felt; words after it faintly', () {
      expect(felt(['Hello', ' there']), [null, words]);
    });

    test('a new paragraph, also when its two line breaks come in two pieces', () {
      expect(felt(['One.', '\n\nTwo']), [null, paragraph]);
      expect(felt(['One.\n', '\nTwo']), [null, paragraph]);
    });

    test('a break already felt is not felt again', () {
      expect(felt(['One.', '\n\nTwo', ' more']), [null, paragraph, words]);
    });

    test('a list item, a heading, a quote', () {
      expect(felt(['Steps:', '\n- first']), [null, paragraph]);
      expect(felt(['Intro', '\n## Part']), [null, paragraph]);
      expect(felt(['So', '\n> quoted']), [null, paragraph]);
    });

    test('a heading or numbered item whose marker came a piece before its space', () {
      expect(felt(['Intro', '\n##', ' Heading', ' more']), [null, words, paragraph, words]);
      expect(felt(['Steps', '\n1.', ' Item']), [null, words, paragraph]);
    });

    test('inside a code block crisp; its fences firmer, each felt once', () {
      expect(felt(['Look:', '\n```dart\n', 'final a = 1;\n\nfinal b', ';\n```', '\nafter']), [
        null,
        paragraph,
        code,
        paragraph,
        words,
      ]);
      expect(felt(['Look:\n', '``', '`dart\n', 'x']), [null, words, paragraph, code]);
    });

    test('a fence of four backticks, three then one, is one fence', () {
      expect(felt(['Look:\n', '```', '`', 'dart\n', 'x']), [null, paragraph, code, code, code]);
      expect(felt(['```\n', 'x\n', '```', '`', '\nafter']), [null, code, paragraph, words, words]);
    });

    test('a new reply, or text that does not go on from the last, starts again unfelt', () {
      final texture = StreamTexture();
      expect(texture.next('```\nold code'), isNull);
      expect(texture.next('```\nold code more'), code);
      expect(texture.next('New'), isNull);
      expect(texture.next('New words'), words);
      expect(texture.next('Other words entirely'), isNull);
      texture.reset();
      expect(texture.next('Other words entirely, and more'), isNull);
    });
  });

  test('the grammar holds: beats in order, strengths in range, texture lighter than outcomes', () {
    for (final h in Haptic.values) {
      expect(h.beats, isNotEmpty, reason: h.name);
      for (var i = 0; i < h.beats.length; i++) {
        final b = h.beats[i];
        expect(b.intensity, inInclusiveRange(0, 1), reason: h.name);
        expect(b.sharpness, inInclusiveRange(0, 1), reason: h.name);
        if (i > 0) expect(b.at, greaterThan(h.beats[i - 1].at), reason: h.name);
      }
    }
    double strongest(Haptic h) => h.beats.map((b) => b.intensity).reduce((a, b) => a > b ? a : b);
    final texture = Haptic.values.where((h) => h.isTexture).map(strongest);
    final outcomes = [Haptic.success, Haptic.approval, Haptic.question, Haptic.error].map(strongest);
    expect(texture.reduce((a, b) => a > b ? a : b), lessThan(outcomes.reduce((a, b) => a < b ? a : b)));
  });
}
