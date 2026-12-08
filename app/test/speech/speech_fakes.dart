import 'dart:typed_data';

import 'package:dsh_app/speech/deepseek_speech.dart';
import 'package:dsh_app/speech/voice_cloud.dart';

class FakeDeepSeek implements DeepSeekSpeech {
  FakeDeepSeek({this.fail});

  final DeepSeekSpeechError? fail;
  final heard = <Uint8List>[];
  String transcript = '你好';
  bool closed = false;

  @override
  DeepSeekSpeechRoute get route => DeepSeekSpeechRoute.apiKey;

  @override
  Future<String> transcribe(Uint8List wav) async {
    heard.add(wav);
    if (fail case final error?) throw error;
    return transcript;
  }

  @override
  void close() => closed = true;
}

class FakeCloud implements VoiceCloud {
  FakeCloud([this.text = '今天天气怎么样']);
  String text;
  Object? fail;
  final heard = <Uint8List>[];

  /// Answers once this completes, when set.
  Future<void>? wait;

  @override
  int get maxSeconds => 118;

  @override
  Future<String> transcribe(Uint8List wav) async {
    heard.add(wav);
    if (wait case final gate?) await gate;
    if (fail case final error?) throw error;
    return text;
  }
}
