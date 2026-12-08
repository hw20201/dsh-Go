import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Endian;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/pet_overlay_actions.dart';
import 'package:dsh_app/state/streaming_asr_model_state.dart';
import 'package:dsh_app/voice/streaming_asr.dart';
import 'package:dsh_app/voice/streaming_asr_download.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../chat/support/composer_fakes.dart' show silentWav;
import 'offline_voice_support.dart';

class _HeldAsr extends StreamingAsr {
  final started = Completer<void>();
  final release = Completer<void>();
  final output = StreamController<StreamingAsrEvent>.broadcast(sync: true);
  bool disposed = false;
  @override
  Stream<StreamingAsrEvent> get events => output.stream;
  @override
  Future<void> start(StreamingAsrModel model) async {
    started.complete();
    await release.future;
  }

  @override
  Future<void> feed(Uint8List pcm16le) async {
    output.add(const StreamingAsrPartial('local'));
  }

  @override
  Future<void> stop({bool finalize = true}) async {
    output.add(const StreamingAsrFinal('local'));
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await output.close();
  }
}

void main() {
  late Directory root;
  late ProviderContainer container;
  late StreamingAsrModelStore store;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('pet-local-voice-');
    store = StreamingAsrModelStore(root);
    container = ProviderContainer(
      overrides: [
        streamingAsrModelProvider.overrideWith(FixedPetVoiceModel.new),
        streamingAsrModelStoreProvider.overrideWith((ref) async => store),
        petVoiceRecognizerFactoryProvider.overrideWithValue(() => StreamingAsr(createDecoder: offlinePetDecoder)),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await root.delete(recursive: true);
  });

  Future<Map> transcribe(Object? wav) async =>
      await container.read(petOverlayActionsProvider).handle(MethodCall('transcribe', {'wav': wav})) as Map;

  test('complete recording is decoded locally with backpressure and no Host dependency', () async {
    final result = await transcribe(silentWav(12));
    expect(result, {'text': 'offline words:192000'});
    expect(store.trial.proven, isTrue);
    expect(store.trial.failed, isFalse);
  });

  test('missing or blocked models never create a recognizer', () async {
    var created = 0;
    container.dispose();
    container = ProviderContainer(
      overrides: [
        streamingAsrModelProvider.overrideWith(
          () => FixedPetVoiceModel(const StreamingAsrModelState(status: StreamingAsrModelStatus.absent)),
        ),
        petVoiceRecognizerFactoryProvider.overrideWithValue(() {
          created++;
          return StreamingAsr(createDecoder: offlinePetDecoder);
        }),
      ],
    );
    expect(await transcribe(silentWav(1)), {'problem': appL10n.petActionVoiceMissing});
    final models = container.read(streamingAsrModelProvider.notifier) as FixedPetVoiceModel;
    models.replace(
      const StreamingAsrModelState(status: StreamingAsrModelStatus.ready, model: offlinePetModel, blocked: true),
    );
    expect(container.read(petVoiceModelProvider), isNull);
    expect(await transcribe(silentWav(1)), {'problem': appL10n.petActionVoiceMissing});
    expect(created, 0);
  });

  test('invalid headers, incomplete samples and oversized recordings are rejected', () async {
    final rate = silentWav(1);
    ByteData.sublistView(rate).setUint32(24, 48000, Endian.little);
    final stereo = silentWav(1);
    ByteData.sublistView(stereo).setUint16(22, 2, Endian.little);
    final broken = silentWav(1);
    broken[0] = 0;
    for (final wav in [null, 'path', Uint8List(8), rate, stereo, broken, silentWav(61)]) {
      expect((await transcribe(wav))['problem'], appL10n.chatVoiceNotHeard);
    }
    expect(store.trial.proven, isFalse);
  });

  test('concurrent decode is busy; model removal drops the old result and releases its decoder', () async {
    final decoder = _HeldAsr();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        streamingAsrModelProvider.overrideWith(FixedPetVoiceModel.new),
        streamingAsrModelStoreProvider.overrideWith((ref) async => store),
        petVoiceRecognizerFactoryProvider.overrideWithValue(() => decoder),
      ],
    );
    final pending = transcribe(silentWav(1));
    await decoder.started.future;
    expect(await transcribe(silentWav(1)), {'problem': appL10n.voiceErrorBusy});
    (container.read(streamingAsrModelProvider.notifier) as FixedPetVoiceModel).replace(
      const StreamingAsrModelState(status: StreamingAsrModelStatus.deleting),
    );
    decoder.release.complete();
    expect(await pending, {'problem': appL10n.petActionVoiceMissing});
    expect(decoder.disposed, isTrue);
    expect(store.trial.failed, isFalse);
  });
}
