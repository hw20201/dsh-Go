import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Uint8List;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/pets/pet_overlay_actions.dart';
import 'package:dsh_app/pets/pet_overlay_bridge.dart';
import 'package:dsh_app/pets/pet_voice_dialog.dart';
import 'package:dsh_app/state/streaming_asr_model_state.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/voice/streaming_asr.dart';
import 'package:dsh_app/voice/streaming_asr_download.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../chat/support/composer_fakes.dart';
import 'offline_voice_support.dart';

class _DelayedBridge extends FakeVoiceBridge {
  Completer<VoicePermission>? permissionReply;
  Completer<void>? startReply;
  Completer<void>? cancelReply;
  Completer<void>? stopReply;
  @override
  Future<VoicePermission> requestPermission() async {
    calls.add('permission');
    return permissionReply?.future ?? permission;
  }

  @override
  Future<void> startRecorder({required int maxSeconds}) async {
    calls.add('recorder:$maxSeconds');
    await startReply?.future;
  }

  @override
  Future<Uint8List?> stop() async {
    calls.add('stop');
    await stopReply?.future;
    return recording;
  }

  @override
  Future<void> cancel() async {
    calls.add('cancel');
    await cancelReply?.future;
  }
}

void main() {
  late Directory root;
  late ProviderContainer container;
  late _DelayedBridge bridge;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('pet-dialog-');
    bridge = _DelayedBridge()..recording = silentWav(1);
    container = ProviderContainer(
      overrides: [
        voiceBridgeProvider.overrideWithValue(bridge),
        streamingAsrModelProvider.overrideWith(FixedPetVoiceModel.new),
        streamingAsrModelStoreProvider.overrideWith((ref) async => StreamingAsrModelStore(root)),
        petVoiceRecognizerFactoryProvider.overrideWithValue(() => StreamingAsr(createDecoder: offlinePetDecoder)),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await root.delete(recursive: true);
  });

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> show(WidgetTester tester, {void Function(String?)? onReturn, Future<void> Function()? configure}) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  final text = await showDialog<String>(
                    context: context,
                    builder: (_) => PetVoiceDialog(text: 'typed draft ', onConfigureVoice: configure),
                  );
                  onReturn?.call(text);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await frames(tester);
  }

  Future<void> remove(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await frames(tester);
  }

  testWidgets('foreground records and returns original draft plus only locally decoded words', (tester) async {
    String? returned;
    await show(tester, onReturn: (text) => returned = text);
    expect(bridge.calls, ['permission', 'recorder:60']);
    expect(container.read(voiceInputActiveProvider), isTrue);
    await tester.tap(find.text(appL10n.petActionVoiceStop));
    for (var i = 0; i < 50 && returned == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(returned, 'typed draft offline words:16000');
    expect(bridge.calls, ['permission', 'recorder:60', 'stop']);
    expect(container.read(voiceInputActiveProvider), isFalse);
    await frames(tester);
    expect(find.byType(PetVoiceDialog), findsNothing);
  });

  testWidgets('missing model keeps the draft and exposes configuration without recording', (tester) async {
    (container.read(streamingAsrModelProvider.notifier) as FixedPetVoiceModel).replace(
      const StreamingAsrModelState(status: StreamingAsrModelStatus.absent),
    );
    var configured = 0;
    String? returned;
    await show(
      tester,
      configure: () async {
        configured++;
      },
      onReturn: (text) => returned = text,
    );
    expect(find.text(appL10n.petActionVoiceMissing), findsOneWidget);
    await tester.tap(find.text(appL10n.voiceSettingsTitle));
    await frames(tester);
    expect(configured, 1);
    expect(bridge.calls, isEmpty);
    await tester.tap(find.text(appL10n.petActionVoiceReturn));
    await frames(tester);
    expect(returned, 'typed draft ');
  });

  testWidgets('an existing chat recording is busy and cannot be cancelled by the pet dialog', (tester) async {
    final chat = container.read(voiceInputActiveProvider.notifier).acquire()!;
    await chat.run(() => bridge.startRecorder(maxSeconds: 30), starts: true);
    await show(tester);
    expect(find.text(appL10n.voiceErrorBusy), findsOneWidget);
    expect(bridge.calls, ['recorder:30']);
    await remove(tester);
    expect(container.read(voiceInputActiveProvider), isTrue);
    expect(bridge.calls, ['recorder:30']);
    await chat.close();
  });

  testWidgets('permission pending reserves the microphone and disposal never cancels a successor', (tester) async {
    bridge.permissionReply = Completer<VoicePermission>();
    await show(tester);
    final owner = container.read(voiceInputActiveProvider.notifier);
    expect(owner.acquire(), isNull);
    await remove(tester);
    expect(owner.acquire(), isNull);
    bridge.permissionReply!.complete(VoicePermission.granted);
    await frames(tester);
    expect(bridge.calls, ['permission']);
    final next = owner.acquire()!;
    await next.run(() => bridge.startRecorder(maxSeconds: 30), starts: true);
    await frames(tester);
    expect(bridge.calls, ['permission', 'recorder:30']);
    await next.close();
  });

  testWidgets('permission granted while inactive releases the attempt and allows a foreground retry', (tester) async {
    bridge.permissionReply = Completer<VoicePermission>();
    await show(tester);
    final owner = container.read(voiceInputActiveProvider.notifier);
    expect(bridge.calls, ['permission']);
    expect(owner.acquire(), isNull);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    bridge.permissionReply!.complete(VoicePermission.granted);
    await frames(tester);
    expect(bridge.calls, ['permission']);
    expect(container.read(voiceInputActiveProvider), isFalse);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    final successor = owner.acquire();
    expect(successor, isNotNull);
    await successor!.close();
    expect(bridge.calls, ['permission']);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await frames(tester);
    expect(bridge.calls, ['permission']);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'typed draft ');
    await tester.tap(find.text(appL10n.petActionVoiceStart));
    await frames(tester);
    expect(bridge.calls, ['permission', 'permission', 'recorder:60']);
    expect(container.read(voiceInputActiveProvider), isTrue);
    await remove(tester);
    expect(bridge.calls, ['permission', 'permission', 'recorder:60', 'cancel']);
    expect(container.read(voiceInputActiveProvider), isFalse);
  });

  testWidgets('a late recorder start finishes cancellation before allowing a new owner', (tester) async {
    bridge.startReply = Completer<void>();
    bridge.cancelReply = Completer<void>();
    await show(tester);
    await remove(tester);
    final owner = container.read(voiceInputActiveProvider.notifier);
    expect(owner.acquire(), isNull);
    bridge.startReply!.complete();
    await frames(tester);
    expect(bridge.calls, ['permission', 'recorder:60', 'cancel']);
    expect(owner.acquire(), isNull);
    bridge.cancelReply!.complete();
    await frames(tester);
    final next = owner.acquire()!;
    await next.run(() => bridge.startRecorder(maxSeconds: 30), starts: true);
    await frames(tester);
    expect(bridge.calls.where((s) => s == 'cancel'), hasLength(1));
    await next.close();
  });

  testWidgets('quick stop followed by disposal waits for the old stop before releasing', (tester) async {
    bridge.stopReply = Completer<void>();
    await show(tester);
    await tester.tap(find.text(appL10n.petActionVoiceStop));
    await frames(tester);
    await remove(tester);
    final owner = container.read(voiceInputActiveProvider.notifier);
    expect(owner.acquire(), isNull);
    bridge.stopReply!.complete();
    await frames(tester);
    final next = owner.acquire()!;
    expect(bridge.calls, ['permission', 'recorder:60', 'stop']);
    await next.close();
  });

  testWidgets('backgrounding cancels the owned recording and preserves typed draft', (tester) async {
    await show(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await frames(tester);
    expect(bridge.calls, ['permission', 'recorder:60', 'cancel']);
    expect(container.read(voiceInputActiveProvider), isFalse);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'typed draft ');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await remove(tester);
  });

  testWidgets('bridge widget installs and removes the production fallback callback', (tester) async {
    final channel = PetOverlayChannel();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        petOverlayChannelProvider.overrideWithValue(channel),
        petOverlayBridgeProvider.overrideWith((ref) {}),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: PetOverlayBridge(child: Scaffold(body: Text('retained home'))),
        ),
      ),
    );
    await frames(tester);
    expect(channel.voiceFallback, isNotNull);
    expect(find.text('retained home'), findsOneWidget);
    await remove(tester);
    expect(channel.voiceFallback, isNull);
  });
}
