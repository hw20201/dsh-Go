import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/ui/bots/bot_chat_page.dart';
import 'package:dsh_app/ui/bots/room_chat_page.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/plus_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'bot_chat_features_support.dart';
import 'bots_golden_test.dart' show goldenBots;
import 'room_continue_test.dart' show frames;

void main() {
  for (final room in [false, true]) {
    final kind = room ? 'room' : 'bot';
    final picker = BotFeaturePicker();
    goldenBots(
      '${kind}_chat_attachments',
      () => room ? const RoomChatPage(roomId: 'r1') : const BotChatPage(botId: 'b2'),
      transport: botFeatureTransport,
      extra: [attachmentPickerProvider.overrideWithValue(picker)],
      before: (tester, _) async {
        await tester.tap(find.byType(AttachButton));
        await frames(tester);
        await tester.tap(find.byType(PlusTile).at(2));
        await frames(tester);
        await tester.runAsync(
          () => precacheImage(MemoryImage(picker.image.bytes), tester.element(find.byType(Composer))),
        );
        tester.widget<Composer>(find.byType(Composer)).controller.text = '请查看图片和说明文件';
        await tester.pump();
      },
    );
    goldenBots(
      '${kind}_chat_permissions',
      () => room ? const RoomChatPage(roomId: 'r1') : const BotChatPage(botId: 'b2'),
      transport: botFeatureTransport,
      before: (tester, _) async {
        await tester.tap(find.byKey(const ValueKey('bot-chat-permissions')));
        await frames(tester);
      },
    );
  }
}
