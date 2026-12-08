import 'package:dsh_app/ui/bots/bot_message_attachments.dart';
import 'package:dsh_app/ui/chat/widgets/image_gallery.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show loadTestFonts;
import 'bot_chat_features_support.dart';
import 'bot_chat_features_test.dart' show openFeatures;
import 'room_continue_test.dart' show frames;
import 'support.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final room in [false, true]) {
    final kind = room ? 'room' : 'bot';
    testWidgets('$kind historical image retries its preview and opens its source part', (tester) async {
      final fake = botFeatureTransport();
      final sessionId = room ? 'historical-room-part' : 'historical-private-part';
      final items = <Object?>[
        {
          'kind': 'user',
          'sessionId': sessionId,
          'images': 1,
          'imageRefs': [
            {'attachmentId': 'old-image', 'mime': 'image/png', 'name': 'diagram.png'},
          ],
        },
      ];
      if (room) {
        fake.roomItems = items;
      } else {
        fake.chatItems = items;
      }
      var previewAttempts = 0;
      fake.handlers['image'] = (payload) {
        if (payload['preview'] == true && previewAttempts++ == 0) {
          throw const DshRemoteException('bot/not-found', 'Preview unavailable');
        }
        return {'mime': 'image/png', 'data': tinyPhoto.split(',').last};
      };
      await openFeatures(tester, fake, room: room);
      expect(find.byIcon(AppIcons.imageBroken), findsOneWidget);
      await tester.tap(find.byIcon(AppIcons.imageBroken));
      await frames(tester);
      final imageCalls = fake.calls.where((call) => call.$1 == 'image').toList();
      expect(imageCalls, hasLength(2));
      expect(imageCalls.last.$2, {'sessionId': sessionId, 'attachmentId': 'old-image', 'preview': true});
      await tester.tap(
        find.descendant(of: find.byType(BotMessageAttachments), matching: find.byType(GestureDetector)).first,
      );
      await frames(tester);
      expect(fake.calls.lastWhere((call) => call.$1 == 'image').$2, {
        'sessionId': sessionId,
        'attachmentId': 'old-image',
        'preview': false,
      });
      expect(find.byType(ImagePager), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final presented in [false, true]) {
      testWidgets('$kind ${presented ? 'presented' : 'attached'} file keeps its locator on refusal and retry', (
        tester,
      ) async {
        final fake = botFeatureTransport();
        final name = presented ? 'result.txt' : 'legacy.txt';
        final items = <Object?>[
          {
            'kind': presented ? 'bot' : 'user',
            'text': presented ? 'The output is ready.' : '',
            'botId': 'b2',
            'sessionId': 'historical-part',
            if (presented)
              'files': [
                {
                  'name': name,
                  'path': '/not-a-phone-path/result.txt',
                  'sessionId': 'declared-output-part',
                  'seq': 77,
                  'index': 1,
                },
              ]
            else
              'fileRefs': [
                {'name': name, 'attachmentId': 'old-file', 'bytes': 12},
              ],
          },
        ];
        if (room) {
          fake.roomItems = items;
        } else {
          fake.chatItems = items;
        }
        fake.handlers['file-download'] = (_) => throw const DshRemoteException('bot/refused', 'File is unavailable');
        await openFeatures(tester, fake, room: room);
        for (var attempt = 0; attempt < 2; attempt++) {
          await tester.tap(find.text(name));
          await frames(tester);
          final calls = fake.calls.where((call) => call.$1 == 'file-download').toList();
          expect(calls, hasLength(attempt + 1), reason: 'a refusal must release the action for a retry');
          expect(
            calls.last.$2,
            presented
                ? {'sessionId': 'declared-output-part', 'seq': 77, 'index': 1}
                : {'sessionId': 'historical-part', 'attachmentId': 'old-file'},
          );
          expect(
            calls.last.$2,
            isNot(contains('path')),
            reason: 'a presented path is descriptive; the Host resolves its declared source',
          );
        }
        expect(find.byType(SnackBar), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
