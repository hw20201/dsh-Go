import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/bots_state.dart';
import 'package:dsh_app/ui/bots/bot_chat_composer.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_chat_features_support.dart';
import 'support.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final room in [false, true]) {
    test('${room ? 'room' : 'bot'} stages images and files, and retries one request identity', () async {
      final fake = botFeatureTransport();
      final picker = BotFeaturePicker();
      final container = dsBotContainer(fake);
      addTearDown(container.dispose);
      final provider = room ? roomChatProvider('r1') : botChatProvider('b2');
      final sub = container.listen(provider, (_, _) {});
      addTearDown(sub.close);
      container.read(dsBotProvider);
      await settle(12);
      var sends = 0;
      fake.handlers['send'] = (_) {
        if (sends++ == 0) throw const DshRemoteException('bot/unavailable', 'Save confirmation pending');
        return true;
      };
      Future<bool> send() => room
          ? container.read(roomChatProvider('r1').notifier).send('', attachments: [picker.image, picker.document])
          : container.read(botChatProvider('b2').notifier).send('', attachments: [picker.image, picker.document]);
      expect(await send(), isFalse);
      expect(await send(), isTrue);
      final submitted = fake.calls.where((call) => call.$1 == 'send').map((call) => call.$2).toList();
      expect(submitted, hasLength(2));
      expect(submitted.first['sessionId'], room ? 'r1' : 'b2');
      expect(submitted.first['requestId'], isNotEmpty);
      expect(submitted.first['requestId'], submitted.last['requestId']);
      expect(submitted.first['images'], hasLength(1));
      expect(submitted.first['files'], hasLength(1));
      expect(fake.endpoints.where((endpoint) => endpoint == 'stage-image'), hasLength(2));
      expect(fake.endpoints.where((endpoint) => endpoint == 'stage-file'), hasLength(2));
    });

    for (final change in ['readOnly', 'removed', if (!room) 'part']) {
      test('${room ? 'room' : 'bot'} upload cannot send after $change', () async {
        final data = botFeatureTeam();
        final fake = botFeatureTransport(team: data);
        final staged = Completer<Object?>();
        fake.handlers['stage-file'] = (_) => staged.future;
        final container = dsBotContainer(fake);
        addTearDown(container.dispose);
        final provider = room ? roomChatProvider('r1') : botChatProvider('b2');
        final sub = container.listen(provider, (_, _) {});
        addTearDown(sub.close);
        container.read(dsBotProvider);
        await settle(12);
        final draft = BotFeaturePicker().document;
        final pending = room
            ? container.read(roomChatProvider('r1').notifier).send('upload', attachments: [draft])
            : container.read(botChatProvider('b2').notifier).send('upload', attachments: [draft]);
        await settle();
        expect(fake.endpoints, contains('stage-file'));
        if (change == 'readOnly') {
          data['readOnly'] = 'another host';
        } else if (change == 'removed') {
          if (room) {
            data['rooms'] = <Object?>[];
          } else {
            (data['bots'] as List).removeWhere((bot) => bot['id'] == 'b2');
          }
        } else {
          (data['bots'] as List).firstWhere((bot) => bot['id'] == 'b2')['sessionId'] = 'new-part';
        }
        await container.read(dsBotProvider.notifier).refresh();
        staged.complete({'id': 'late-upload'});
        expect(await pending, isFalse);
        expect(fake.endpoints, isNot(contains('send')));
      });
    }
  }

  test('pending attachment-only messages settle only against matching attachment kinds', () {
    final picker = BotFeaturePicker();
    final pending = [
      DsBotPending('', DateTime(2026), attachments: [picker.document]),
    ];
    expect(settlePending(pending, [const DsBotItem(kind: DsBotItemKind.user)]), hasLength(1));
    final echoed = DsBotItem.fromJson({
      'kind': 'user',
      'text': '',
      'fileRefs': [
        {'attachmentId': 'f1', 'name': 'notes.txt', 'bytes': 13},
      ],
    });
    expect(settlePending(pending, [echoed]), isEmpty);
  });

  test('Bot picker limits the actual staging path and aggregate memory', () {
    final tooLarge = DraftAttachment.sniff('large.bin', Uint8List(DsBotApi.maxStagedBytes + 1));
    expect(botAttachmentProblem(tooLarge, 0), isNotNull);
    final small = DraftAttachment.sniff('one.bin', Uint8List.fromList([1]));
    expect(botAttachmentProblem(small, maxDsBotMessageBytes), isNotNull);
    expect(botAttachmentProblem(small, 0), isNull);
  });
}
