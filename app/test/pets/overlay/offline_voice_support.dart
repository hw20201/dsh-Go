import 'dart:typed_data';

import 'package:dsh_app/state/streaming_asr_model_state.dart';
import 'package:dsh_app/voice/streaming_asr.dart';

const offlinePetModel = StreamingAsrModel(encoder: 'fixture', decoder: 'fixture', joiner: 'fixture', tokens: 'fixture');

class FixedPetVoiceModel extends StreamingAsrModelController {
  FixedPetVoiceModel([
    this.initial = const StreamingAsrModelState(status: StreamingAsrModelStatus.ready, model: offlinePetModel),
  ]);
  final StreamingAsrModelState initial;
  @override
  StreamingAsrModelState build() => initial;
  void replace(StreamingAsrModelState next) => state = next;
}

StreamingAsrDecoder offlinePetDecoder(StreamingAsrModel model) => _Decoder();

class _Decoder implements StreamingAsrDecoder {
  int samples = 0;
  @override
  void feed(Float32List input) => samples += input.length;
  @override
  String get text => 'offline words:$samples';
  @override
  bool get isEndpoint => false;
  @override
  void reset() => samples = 0;
  @override
  void finish() {}
  @override
  void close() {}
}
