// Foreground fallback for the floating microphone. Audio stays on the device;
// only the edited transcription is returned to the pet's draft.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/streaming_asr_model_state.dart';
import '../state/voice_state.dart';
import '../ui/theme/app_icons.dart';
import 'pet_overlay_actions.dart';

enum _RecordingPhase { idle, starting, recording, transcribing }

class PetVoiceDialog extends ConsumerStatefulWidget {
  const PetVoiceDialog({super.key, required this.text, this.onConfigureVoice});
  final String text;
  final Future<void> Function()? onConfigureVoice;

  @override
  ConsumerState<PetVoiceDialog> createState() => _PetVoiceDialogState();
}

class _PetVoiceDialogState extends ConsumerState<PetVoiceDialog> with WidgetsBindingObserver {
  late final TextEditingController _input;
  late final VoiceBridge _bridge;
  StreamSubscription<VoiceEvent>? _events;
  _RecordingPhase _phase = _RecordingPhase.idle;
  String? _message;
  bool _autoStarted = false;
  VoiceRecordingLease? _recording;
  Future<void>? _releasing;
  bool _permissionBlocked = false;
  int _attempt = 0;

  bool get _resumed => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _input = TextEditingController(text: widget.text)..selection = TextSelection.collapsed(offset: widget.text.length);
    _bridge = ref.read(voiceBridgeProvider);
    _events = _bridge.events.listen((event) {
      if (_recording == null || !mounted || (_phase != _RecordingPhase.starting && _phase != _RecordingPhase.recording)) {
        return;
      }
      if (event is VoiceLimit) {
        unawaited(_stop());
      } else if (event is VoiceError) {
        _cancelRecording();
        setState(
          () => _message = event.code == VoiceError.permission ? appL10n.voiceErrorPermission : appL10n.voiceErrorAudio,
        );
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoStart());
  }

  void _autoStart() {
    if (!mounted || _autoStarted || !_resumed) return;
    if (ref.read(streamingAsrModelProvider).status == StreamingAsrModelStatus.checking) return;
    _autoStarted = true;
    unawaited(_start());
  }

  Future<void> _start() async {
    if (_releasing case final pending?) await pending;
    if (!mounted || !_resumed || _phase != _RecordingPhase.idle) return;
    if (ref.read(petVoiceModelProvider) == null) {
      setState(() => _message = appL10n.petActionVoiceMissing);
      return;
    }
    final recording = ref.read(voiceInputActiveProvider.notifier).acquire();
    if (recording == null) {
      setState(() => _message = appL10n.voiceErrorBusy);
      return;
    }
    _recording = recording;
    final attempt = ++_attempt;
    bool current() => mounted && attempt == _attempt && _resumed;
    setState(() {
      _phase = _RecordingPhase.starting;
      _message = null;
      _permissionBlocked = false;
    });
    try {
      final permission = await recording.run(_bridge.requestPermission);
      if (!current()) return;
      if (permission != VoicePermission.granted) {
        setState(() {
          _permissionBlocked = permission == VoicePermission.blocked;
          _message = appL10n.voiceErrorPermission;
        });
        return;
      }
      await recording.run(() => _bridge.startRecorder(maxSeconds: 60), starts: true);
      if (!current()) return;
      setState(() => _phase = _RecordingPhase.recording);
    } catch (_) {
      if (current()) setState(() => _message = appL10n.voiceErrorAudio);
    } finally {
      if (mounted && attempt == _attempt && identical(_recording, recording) && _phase == _RecordingPhase.starting) {
        _releaseRecording(recording);
        setState(() => _phase = _RecordingPhase.idle);
      }
    }
  }

  Future<void> _stop() async {
    final recording = _recording;
    if (recording == null || _phase != _RecordingPhase.recording) return;
    final attempt = _attempt;
    bool current() => mounted && attempt == _attempt;
    setState(() => _phase = _RecordingPhase.transcribing);
    try {
      final wav = await recording.run(_bridge.stop, ends: true);
      if (!current()) return;
      final result = await ref.read(petOverlayActionsProvider).handle(MethodCall('transcribe', {'wav': wav}));
      if (!current()) return;
      if (result is Map && result['text'] is String && (result['text'] as String).trim().isNotEmpty) {
        final text = result['text'] as String;
        _input.text = [_input.text.trimRight(), text.trim()].where((s) => s.isNotEmpty).join(' ');
        _input.selection = TextSelection.collapsed(offset: _input.text.length);
        _return();
      } else {
        setState(
          () => _message = result is Map && result['problem'] is String
              ? result['problem'] as String
              : appL10n.chatVoiceNotHeard,
        );
      }
    } catch (_) {
      if (current()) setState(() => _message = appL10n.voiceErrorAudio);
    } finally {
      _releaseRecording(recording);
      if (current()) setState(() => _phase = _RecordingPhase.idle);
    }
  }

  void _releaseRecording([VoiceRecordingLease? expected]) {
    final recording = _recording;
    if (expected != null && !identical(expected, recording)) return;
    if (recording == null) return;
    _recording = null;
    _releasing = recording.close().catchError((Object _) {}).whenComplete(() => _releasing = null);
  }

  void _cancelRecording() {
    _attempt++;
    _releaseRecording();
    _phase = _RecordingPhase.idle;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _autoStart();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _cancelRecording();
      if (mounted) setState(() {});
    }
  }

  void _return() {
    if (mounted) Navigator.of(context).pop(_input.text);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelRecording();
    unawaited(_events?.cancel());
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(streamingAsrModelProvider, (_, next) {
      if (next.status != StreamingAsrModelStatus.checking) scheduleMicrotask(_autoStart);
    });
    final modelMissing = ref.watch(petVoiceModelProvider) == null;
    final recording = _phase == _RecordingPhase.recording;
    return AlertDialog(
      title: Text(appL10n.petActionVoiceTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: _input, maxLines: 4, minLines: 2, enabled: _phase == _RecordingPhase.idle),
          if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
          if (modelMissing && widget.onConfigureVoice != null)
            TextButton(
              onPressed: () async {
                await widget.onConfigureVoice!();
                if (mounted) {
                  _autoStarted = false;
                  _autoStart();
                }
              },
              child: Text(appL10n.voiceSettingsTitle),
            ),
          if (_permissionBlocked)
            TextButton(onPressed: () => unawaited(_bridge.openSettings()), child: Text(appL10n.commonSettings)),
        ],
      ),
      actions: [
        TextButton(onPressed: _return, child: Text(appL10n.petActionVoiceReturn)),
        FilledButton.icon(
          onPressed: _phase == _RecordingPhase.starting || _phase == _RecordingPhase.transcribing || modelMissing
              ? null
              : () => unawaited(recording ? _stop() : _start()),
          icon: Icon(recording ? AppIcons.stop : AppIcons.voice),
          label: Text(recording ? appL10n.petActionVoiceStop : appL10n.petActionVoiceStart),
        ),
      ],
    );
  }
}
