import 'dart:async';

// Voice input: the platform bridge (a seam for tests).

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/chat/voice/voice_bridge.dart';
export '../ui/chat/voice/voice_bridge.dart' show VoiceBridge, VoiceEvent, VoicePermission, VoiceLimit, VoiceError;

final voiceBridgeProvider = Provider<VoiceBridge>((ref) => MethodChannelVoiceBridge());

/// Asked once per page that shows them.
final voiceCapabilitiesProvider = FutureProvider.autoDispose<VoiceCapabilities>(
  (ref) => ref.watch(voiceBridgeProvider).capabilities(),
);

/// One owner of the shared native microphone, including pending cleanup.
class VoiceInputActiveController extends Notifier<bool> {
  Object? _owner;
  @override
  bool build() => false;

  /// Reserve synchronously before permission or native start can yield.
  VoiceRecordingLease? acquire() {
    if (!ref.mounted || state || _owner != null) return null;
    final owner = _owner = Object();
    state = true;
    return VoiceRecordingLease(ref.read(voiceBridgeProvider), () {
      if (identical(_owner, owner)) {
        _owner = null;
        if (ref.mounted) state = false;
      }
    });
  }

  void set(bool active) {
    if (ref.mounted && _owner == null && active != state) state = active;
  }
}

final voiceInputActiveProvider = NotifierProvider<VoiceInputActiveController, bool>(VoiceInputActiveController.new);

/// Keeps the microphone reserved until every issued native call has settled.
/// Closing during permission never starts recording; closing during start waits
/// for it and cancels that recording before allowing a successor.
class VoiceRecordingLease {
  VoiceRecordingLease(this._bridge, this._release);
  final VoiceBridge _bridge;
  final void Function() _release;
  Future<void> _pending = Future.value();
  Future<void>? _closing;
  bool _started = false;

  Future<T> run<T>(Future<T> Function() action, {bool starts = false, bool ends = false}) {
    if (_closing != null) return Future.error(StateError('Voice recording has been released'));
    final result = _pending.then((_) async {
      if (starts) _started = true;
      final value = await action();
      if (ends) _started = false;
      return value;
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> close() => _closing ??= () async {
    try {
      await _pending;
      if (_started) await _bridge.cancel();
    } finally {
      _release();
    }
  }();
}
