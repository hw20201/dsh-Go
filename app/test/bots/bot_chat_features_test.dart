import 'dart:async';

import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/bots_state.dart';
import 'package:dsh_app/ui/bots/bot_chat_page.dart';
import 'package:dsh_app/ui/bots/bot_permission_sheet.dart';
import 'package:dsh_app/ui/bots/room_chat_page.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/plus_panel.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show usePhoneView, loadTestFonts;
import '../shell/golden_harness.dart' show goldenApp;
import 'bot_chat_features_support.dart';
import 'room_continue_test.dart' show frames;
import 'support.dart';

Future<void> openFeatures(
  WidgetTester tester,
  FakeDsBotTransport fake, {
  bool room = false,
  BotFeaturePicker? picker,
}) async {
  usePhoneView(tester);
  await tester.pumpWidget(
    goldenApp(
      home: room ? const RoomChatPage(roomId: 'r1') : const BotChatPage(botId: 'b2'),
      brightness: Brightness.light,
      overrides: [...dsBotOverrides(fake), attachmentPickerProvider.overrideWithValue(picker ?? BotFeaturePicker())],
    ),
  );
  await frames(tester);
}

Future<void> pickFeatureFiles(WidgetTester tester) async {
  await tester.tap(find.byType(AttachButton));
  await frames(tester);
  await tester.tap(find.byType(PlusTile).at(2));
  await frames(tester);
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final room in [false, true]) {
    testWidgets('${room ? 'room' : 'bot'} attachment-only UI sends both staged types and keeps failed draft', (
      tester,
    ) async {
      final fake = botFeatureTransport();
      var sendCount = 0;
      fake.handlers['send'] = (_) {
        if (sendCount++ == 0) throw const DshRemoteException('bot/unavailable', 'Not confirmed');
        return true;
      };
      await openFeatures(tester, fake, room: room);
      await pickFeatureFiles(tester);
      var composer = tester.widget<Composer>(find.byType(Composer));
      expect(composer.hasAttachments, isTrue);
      expect(tester.widget<ComposerTray>(find.byType(ComposerTray)).items, hasLength(2));
      composer.onSend();
      await frames(tester);
      expect(find.byType(ComposerTray), findsOneWidget);
      expect(composer.controller.text, isEmpty);
      composer = tester.widget<Composer>(find.byType(Composer));
      composer.onSend();
      await frames(tester);
      expect(tester.widget<Composer>(find.byType(Composer)).hasAttachments, isFalse);
      final sends = fake.calls.where((call) => call.$1 == 'send').map((call) => call.$2).toList();
      expect(sends, hasLength(2));
      expect(sends.first['requestId'], sends.last['requestId']);
      expect(sends.last['sessionId'], room ? 'r1' : 'b2');
      expect(sends.last['files'], hasLength(1));
      expect(sends.last['images'], hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('${room ? 'room' : 'bot'} full-access requires confirmation and checks authoritative echo', (
      tester,
    ) async {
      final fake = botFeatureTransport();
      await openFeatures(tester, fake, room: room);
      await tester.tap(find.byKey(const ValueKey('bot-chat-permissions')));
      await frames(tester);
      await tester.tap(find.byKey(const ValueKey('bot-permission-danger-full-access')));
      await frames(tester);
      expect(fake.endpoints.where((e) => e == 'update-bot' || e == 'update-room'), isEmpty);
      await tester.tap(find.byKey(const ValueKey('risk-confirm')));
      await frames(tester);
      final write = fake.calls.where((call) => call.$1 == (room ? 'update-room' : 'update-bot')).single;
      expect(write.$2, {'id': room ? 'r1' : 'b2', 'permission': 'danger-full-access'});
      expect(find.byType(BotPermissionSheet), findsNothing);
      expect(fake.endpoints.where((e) => e == 'state').length, greaterThanOrEqualTo(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('${room ? 'room' : 'bot'} ignores a superseded permission echo', (tester) async {
      final fake = botFeatureTransport();
      await openFeatures(tester, fake, room: room);
      await tester.tap(find.byKey(const ValueKey('bot-chat-permissions')));
      await frames(tester);
      Map<String, Object?> snapshot(int revision, String permission) {
        final data = botFeatureTeam()..['revision'] = revision;
        final target =
            (data[room ? 'rooms' : 'bots'] as List).firstWhere((target) => target['id'] == (room ? 'r1' : 'b2')) as Map;
        target['permission'] = permission;
        return data;
      }

      final older = Completer<Object?>();
      final newest = snapshot(9, 'danger-full-access');
      var reads = 0;
      fake.handlers[room ? 'update-room' : 'update-bot'] = (_) => true;
      fake.handlers['state'] = (_) => reads++ == 0 ? older.future : newest;
      await tester.tap(find.byKey(const ValueKey('bot-permission-read-only')));
      await tester.pump();
      expect(reads, 1);
      final container = ProviderScope.containerOf(tester.element(find.byType(Composer)));
      await container.read(dsBotProvider.notifier).refresh();
      older.complete(snapshot(8, 'read-only'));
      await frames(tester);
      final shown = container.read(dsBotProvider).team!;
      expect(shown.revision, 9);
      expect(room ? shown.room('r1')!.permission : shown.bot('b2')!.permission, 'danger-full-access');
      expect(
        find.byType(BotPermissionSheet),
        findsOneWidget,
        reason: 'an older matching echo must not confirm a newer conflicting permission',
      );
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('bot-permission-read-only'))).enabled, isTrue);
      expect(tester.takeException(), isNull);
    });

    for (final failure in ['refused', 'echo mismatch', 'read failure']) {
      testWidgets('${room ? 'room' : 'bot'} permission stays open on $failure', (tester) async {
        final fake = botFeatureTransport();
        await openFeatures(tester, fake, room: room);
        final endpoint = room ? 'update-room' : 'update-bot';
        fake.handlers[endpoint] = (_) {
          if (failure == 'refused') throw const DshRemoteException('bot/refused', 'Denied');
          if (failure == 'read failure') fake.handlers['state'] = (_) => throw const DshTransportException('lost');
          return true;
        };
        await tester.tap(find.byKey(const ValueKey('bot-chat-permissions')));
        await frames(tester);
        await tester.tap(find.byKey(const ValueKey('bot-permission-read-only')));
        await frames(tester);
        expect(find.byType(BotPermissionSheet), findsOneWidget);
        expect(fake.endpoints.where((e) => e == endpoint), hasLength(1));
        final tile = tester.widget<ListTile>(find.byKey(const ValueKey('bot-permission-read-only')));
        expect(tile.enabled, isTrue, reason: 'a refusal leaves a recovery path');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('room can explicitly restore each Bot permission', (tester) async {
    final fake = botFeatureTransport();
    await openFeatures(tester, fake, room: true);
    await tester.tap(find.byKey(const ValueKey('bot-chat-permissions')));
    await frames(tester);
    await tester.tap(find.byKey(const ValueKey('bot-permission-inherit')));
    await frames(tester);
    final call = fake.calls.singleWhere((call) => call.$1 == 'update-room');
    expect(call.$2, {'id': 'r1', 'permission': null});
    final container = ProviderScope.containerOf(tester.element(find.byType(Composer)));
    expect(
      container.read(dsBotProvider).team!.room('r1')!.permission,
      isNull,
      reason: 'the same confirmed snapshot must update the shared team',
    );
    expect(
      find.byType(BotPermissionSheet),
      findsNothing,
      reason: tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).join(' | '),
    );
  });

  testWidgets('a late picker cannot populate a different Bot part', (tester) async {
    final data = botFeatureTeam();
    final fake = botFeatureTransport(team: data);
    final result = Completer<PickedAttachments>();
    final picker = BotFeaturePicker(files: result.future);
    await openFeatures(tester, fake, picker: picker);
    await pickFeatureFiles(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(Composer)));
    (data['bots'] as List).firstWhere((bot) => bot['id'] == 'b2')['sessionId'] = 'next-part';
    await container.read(dsBotProvider.notifier).refresh();
    result.complete(PickedAttachments([picker.document]));
    await frames(tester);
    expect(tester.widget<Composer>(find.byType(Composer)).hasAttachments, isFalse);
    expect(fake.endpoints, isNot(contains('send')));
  });

  testWidgets('picker releases its busy state when a read-only host refuses its result', (tester) async {
    final data = botFeatureTeam();
    final fake = botFeatureTransport(team: data);
    final result = Completer<PickedAttachments>();
    final picker = BotFeaturePicker(files: result.future);
    await openFeatures(tester, fake, picker: picker);
    await pickFeatureFiles(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(Composer)));
    data['readOnly'] = 'another host';
    await container.read(dsBotProvider.notifier).refresh();
    result.complete(PickedAttachments([picker.document]));
    await frames(tester);
    expect(tester.widget<Composer>(find.byType(Composer)).hasAttachments, isFalse);
    data.remove('readOnly');
    await container.read(dsBotProvider.notifier).refresh();
    await frames(tester);
    picker.files = null;
    expect(tester.widget<AttachButton>(find.byType(AttachButton)).onPressed, isNotNull);
    await pickFeatureFiles(tester);
    expect(tester.widget<Composer>(find.byType(Composer)).hasAttachments, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy host preserves plain composer without unsupported actions', (tester) async {
    final fake = FakeDsBotTransport(team: sampleTeam(working: false));
    await openFeatures(tester, fake);
    expect(find.byType(AttachButton), findsNothing);
    expect(find.byKey(const ValueKey('bot-chat-permissions')), findsNothing);
    expect(tester.widget<Composer>(find.byType(Composer)).connected, isTrue);
  });
}
