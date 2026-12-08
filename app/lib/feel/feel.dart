// 触感反馈 (设置 → 界面): what the hand feels when something happens.
// The haptics are a small grammar (feel_patterns.dart).
//
// Android and iOS go through `dsh/feel` (android/.../feel/FeelPlugin.kt,
// ios/Runner/FeelChannel.swift), which get every pattern once at startup and
// play them as the phone's finest effects; without it (HarmonyOS, Android 9
// and older, tests) each beat is Flutter's own HapticFeedback.
// Nothing is felt with the app in the background.

import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'feel_patterns.dart';

export 'feel_patterns.dart' show Haptic;

/// What a reply adds as it streams in.
enum StreamBeat { words, paragraph, code }

final _paragraphBreak = RegExp(r'\n[ \t]*\n|\n(?:#{1,6} |[-*+] |\d+[.)] |> )');

/// A streaming reply's texture, piece by piece: inside a code block crisp, a new paragraph (or list
/// item, heading, quote, fence) a little firmer, words faint. Each piece is read on its own and a
/// few characters before it, so a long reply costs no more per piece than a short one.
class StreamTexture {
  /// How long the text was last time; -1 after a reset.
  int _last = -1;

  /// Its last few characters: the next text must go on from them to be the same reply.
  String _tail = '';

  /// Fences so far: odd while inside a code block.
  int _fences = 0;

  /// The run of backticks the text so far ends in: its third makes a fence, more are the same one.
  int _tickRun = 0;

  /// What [text] added since last time; null for the first piece after a reset, or for text that
  /// isn't the last one grown (a new reply, a restored one: they look alike, so neither is felt).
  StreamBeat? next(String text) {
    final last = _last;
    final grown = last >= 0 && text.length >= last && text.startsWith(_tail, last - _tail.length);
    if (!grown) {
      _fences = 0;
      _tickRun = 0;
      _fencesIn(text, 0);
      _remember(text);
      return null;
    }
    if (text.length == last) return null;
    final fences = _fencesIn(text, last);
    _remember(text);
    if (fences > 0) return StreamBeat.paragraph;
    if (_fences.isOdd) return StreamBeat.code;
    // A break counts only if it ends in the new text, so none is felt twice; it is looked for from
    // 8 characters back, for one split across pieces (`Intro\n##`, then ` Heading`).
    if (_paragraphBreak.allMatches(text, max(0, last - 8)).any((m) => m.end > last)) return StreamBeat.paragraph;
    return StreamBeat.words;
  }

  /// The fences [text] makes from [from] on, counted in: a run of backticks is a fence when its
  /// third arrives, in whichever piece that is.
  int _fencesIn(String text, int from) {
    var fences = 0;
    for (var i = from; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x60) {
        if (++_tickRun == 3) fences++;
      } else {
        _tickRun = 0;
      }
    }
    _fences += fences;
    return fences;
  }

  /// The next text starts a new reply.
  void reset() {
    _last = -1;
    _tail = '';
    _fences = 0;
    _tickRun = 0;
  }

  void _remember(String text) {
    _last = text.length;
    _tail = text.substring(max(0, text.length - 8));
  }
}

/// A switch's onChanged with the toggle felt: `Switch(onChanged: feelToggle(set))`.
ValueChanged<bool>? feelToggle(ValueChanged<bool>? onChanged) => onChanged == null
    ? null
    : (value) {
        Feel.toggle(value);
        onChanged(value);
      };

@immutable
class FeelPrefs {
  const FeelPrefs({this.haptics = true, this.streamHaptics = true});

  final bool haptics;

  /// The texture while a reply streams in: its words, paragraphs and tools (under [haptics]).
  final bool streamHaptics;

  FeelPrefs copyWith({bool? haptics, bool? streamHaptics}) => FeelPrefs(
    haptics: haptics ?? this.haptics,
    streamHaptics: streamHaptics ?? this.streamHaptics,
  );
}

abstract final class Feel {
  static const _channel = MethodChannel('dsh/feel');
  static const _hapticsKey = 'feel.haptics';
  static const _streamKey = 'feel.stream_haptics';

  /// The closest two texture beats come: about eleven a second.
  static const streamGap = Duration(milliseconds: 90);

  /// A paragraph's beat may come this soon after a word's.
  static const breakGap = Duration(milliseconds: 45);

  /// The person's choices; the settings rows listen to it.
  static final prefs = ValueNotifier(const FeelPrefs());

  static bool _nativeHaptics = false;
  static DateTime? _lastTexture;

  /// The launch haptic waiting for preferences; [hush] drops it.
  static Object? _pendingLaunch;

  /// Done once the stored choices are read (made as [load] starts): [launch] decides with them.
  static Completer<void>? _prefsLoaded;

  /// Leaving the front retires queued feedback before this app is active again.
  static AppLifecycleListener? _lifecycle;

  /// At startup: the stored choices, what the platform can do, and the patterns.
  static Future<void> load() async {
    final prefsLoaded = _prefsLoaded = Completer<void>();
    try {
      final stored = await SharedPreferences.getInstance();
      prefs.value = FeelPrefs(
        haptics: stored.getBool(_hapticsKey) ?? true,
        streamHaptics: stored.getBool(_streamKey) ?? true,
      );
      prefsLoaded.complete();
      try {
        final probe = await _channel.invokeMapMethod<String, Object?>('probe');
        _nativeHaptics = probe?['haptics'] == true;
        if (_nativeHaptics) {
          _watchPending();
          await _channel.invokeMethod<void>('patterns', {
            for (final h in Haptic.values) h.name: [for (final b in h.beats) b.wire],
          });
        }
      } on MissingPluginException {
        return;
      }
    } finally {
      if (!prefsLoaded.isCompleted) prefsLoaded.complete();
    }
  }

  static Future<void> set(FeelPrefs value) async {
    if (!value.haptics) _cancelTimedBeats();
    prefs.value = value;
    final stored = await SharedPreferences.getInstance();
    await Future.wait([
      stored.setBool(_hapticsKey, value.haptics),
      stored.setBool(_streamKey, value.streamHaptics),
    ]);
  }

  static void tick() => haptic(Haptic.tick);
  static void tap() => haptic(Haptic.tap);

  /// A long press opening a menu, or picking something up.
  static void press() => moment(Haptic.press);

  /// Something deleted, or a hold that went all the way.
  static void thud() => moment(Haptic.thud);

  /// A switch turned [on] or off.
  static void toggle(bool on) => moment(on ? Haptic.on : Haptic.off);

  /// An event felt in its own rhythm.
  static void moment(Haptic kind) => haptic(kind);

  /// A reply grew by [beat]: a texture beat at most every [streamGap] (a paragraph's sooner).
  static void stream([StreamBeat beat = StreamBeat.words]) => _texture(switch (beat) {
    StreamBeat.words => Haptic.stream,
    StreamBeat.paragraph => Haptic.streamBreak,
    StreamBeat.code => Haptic.streamCode,
  });

  /// A tool started, came back or failed while the reply is on screen.
  static void tool({bool? ok}) => _texture(switch (ok) {
    null => Haptic.toolStart,
    true => Haptic.toolDone,
    false => Haptic.toolFail,
  });

  static void _texture(Haptic kind) {
    if (!prefs.value.streamHaptics) return;
    final now = clock.now();
    final last = _lastTexture;
    final gap = kind == Haptic.stream || kind == Haptic.streamCode ? streamGap : breakGap;
    if (last != null && now.difference(last) < gap) return;
    _lastTexture = now;
    haptic(kind);
  }

  static void haptic(Haptic kind) {
    if (!prefs.value.haptics || !_inFront) return;
    if (_nativeHaptics) {
      unawaited(_channel.invokeMethod<void>('haptic', kind.name).catchError((Object _) {}));
      return;
    }
    final taps = [
      for (final beat in kind.beats)
        if (beat.swell == 0) beat,
    ];
    // A swell alone is nothing Flutter's own can play.
    if (taps.isEmpty) return;
    if (!_timedBeats) {
      // One beat, the strongest: the rhythm needs timers that would outlive a test.
      _flutterBeat(taps.reduce((a, b) => b.intensity > a.intensity ? b : a));
      return;
    }
    for (final beat in taps) {
      if (beat.at == 0) {
        _flutterBeat(beat);
      } else {
        _watchPending();
        final timers = _beatsToCome.putIfAbsent(kind, () => []);
        late final Timer timer;
        timer = Timer(Duration(milliseconds: beat.at), () {
          timers.remove(timer);
          if (_inFront && prefs.value.haptics) _flutterBeat(beat);
        });
        timers.add(timer);
      }
    }
  }

  /// HarmonyOS has no `dsh/feel`: the beats are timed here.
  static bool _timedBeats = Platform.operatingSystem == 'ohos';

  /// The timed beats still to come, by haptic: [hush] cancels the launch's.
  static final _beatsToCome = <Haptic, List<Timer>>{};

  static void _cancelTimedBeats() {
    for (final timers in _beatsToCome.values) {
      for (final timer in timers) {
        timer.cancel();
      }
    }
    _beatsToCome.clear();
  }

  @visibleForTesting
  static set debugTimedBeats(bool value) => _timedBeats = value;

  /// The nearest of Flutter's four.
  static void _flutterBeat(Beat beat) => unawaited(switch (beat.intensity) {
    < .42 => HapticFeedback.selectionClick(),
    < .62 => HapticFeedback.lightImpact(),
    < .85 => HapticFeedback.mediumImpact(),
    _ => HapticFeedback.heavyImpact(),
  });

  /// The launch screen's motion starts: its haptic, after the stored choices arrive (within [wait]).
  static Future<void> launch({Duration wait = const Duration(milliseconds: 250)}) async {
    final pending = _pendingLaunch = Object();
    // Even with no load in progress, yield so a skipped launch can retire its pending haptic.
    await (_prefsLoaded?.future ?? Future<void>.value()).timeout(wait, onTimeout: () {});
    // Skipped while it waited: the picture it belongs to is gone.
    if (!identical(pending, _pendingLaunch)) return;
    _pendingLaunch = null;
    haptic(Haptic.launch);
  }

  /// Cuts [kind] short, including pending native and HarmonyOS beats. A skipped launch also
  /// retires one still waiting for preferences.
  static void hush(Haptic kind) {
    if (kind == Haptic.launch) _pendingLaunch = null;
    for (final timer in _beatsToCome.remove(kind) ?? const <Timer>[]) {
      timer.cancel();
    }
    if (!_nativeHaptics) return;
    unawaited(_channel.invokeMethod<void>('stop', kind.name).catchError((Object _) {}));
  }

  static void _watchPending() {
    _lifecycle ??= AppLifecycleListener(onHide: _stopPending, onPause: _stopPending);
  }

  static void _stopPending() {
    _cancelTimedBeats();
    if (_nativeHaptics) unawaited(_channel.invokeMethod<void>('stopPending').catchError((Object _) {}));
  }

  static bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  @visibleForTesting
  static void debugReset({bool native = false}) {
    prefs.value = const FeelPrefs();
    _nativeHaptics = native;
    _lastTexture = null;
    _pendingLaunch = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    _prefsLoaded = null;
    _timedBeats = Platform.operatingSystem == 'ohos';
    _cancelTimedBeats();
  }
}
