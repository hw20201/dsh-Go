import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/speech/deepseek_speech.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'speech_fakes.dart';

void main() {
  group('DirectDeepSeekSpeech', () {
    for (final (status, failure) in [
      (401, DeepSeekSpeechFailure.unauthorized),
      (402, DeepSeekSpeechFailure.insufficientBalance),
      (400, DeepSeekSpeechFailure.rejected),
      (429, DeepSeekSpeechFailure.rateLimited),
      (503, DeepSeekSpeechFailure.busy),
    ]) {
      test('HTTP $status is ${failure.name}, with the service\'s words and no key', () async {
        final client = MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': {'message': 'reason $status'},
            }),
            status,
          ),
        );
        final speech = DirectDeepSeekSpeech('sk-secret', client: () => client);
        await expectLater(
          speech.transcribe(Uint8List(44)),
          throwsA(
            isA<DeepSeekSpeechError>()
                .having((e) => e.failure, 'failure', failure)
                .having((e) => e.detail, 'detail', 'reason $status')
                .having((e) => e.toString(), 'text', isNot(contains('sk-secret'))),
          ),
        );
      });
    }

    test('ASR sends the WAV as multipart file and returns the text', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response.bytes(
          utf8.encode(jsonEncode({'request_id': 'r', 'text': ' 上海今天天气怎么样？ ', 'duration_ms': 3200})),
          200,
        );
      });
      final text = await DirectDeepSeekSpeech('sk-a', client: () => client).transcribe(Uint8List(100));
      expect(text, '上海今天天气怎么样？');
      expect(seen.url.path, '/v1/tools/asr');
      expect(seen.headers['content-type'], startsWith('multipart/form-data'));
      expect(seen.body, contains('name="file"; filename="speech.wav"'));
    });

    test('ASR refuses a recording over 8 MiB without asking', () async {
      var asked = false;
      final client = MockClient((_) async {
        asked = true;
        return http.Response('{}', 200);
      });
      await expectLater(
        DirectDeepSeekSpeech('k', client: () => client).transcribe(Uint8List(deepSeekAsrMaxBytes + 1)),
        throwsA(isA<DeepSeekSpeechError>().having((e) => e.failure, 'failure', DeepSeekSpeechFailure.tooLarge)),
      );
      expect(asked, isFalse);
    });
  });

  group('AccountThenKeySpeech', () {
    setUp(resetDeepSeekAccountRefusal);

    test('a refused account transcribes with the key, and reuses it for later recordings', () async {
      final account = FakeDeepSeek(fail: const DeepSeekSpeechError(DeepSeekSpeechFailure.signIn));
      final key = FakeDeepSeek();
      var keys = 0;
      final speech = AccountThenKeySpeech(account, () {
        keys++;
        return key;
      });
      expect(await speech.transcribe(Uint8List(4)), '你好');
      expect(await speech.transcribe(Uint8List(4)), '你好');
      expect(account.heard, hasLength(1));
      expect(key.heard, hasLength(2));
      expect(keys, 1);
      expect(account.closed, isFalse, reason: 'requests already on the account finish');
    });

    test('other failures are the account\'s own and are not retried with the key', () async {
      final account = FakeDeepSeek(fail: const DeepSeekSpeechError(DeepSeekSpeechFailure.insufficientBalance));
      final key = FakeDeepSeek();
      final speech = AccountThenKeySpeech(account, () => key);
      await expectLater(
        speech.transcribe(Uint8List(4)),
        throwsA(
          isA<DeepSeekSpeechError>().having((e) => e.failure, 'failure', DeepSeekSpeechFailure.insufficientBalance),
        ),
      );
      expect(key.heard, isEmpty);
    });
  });
}
