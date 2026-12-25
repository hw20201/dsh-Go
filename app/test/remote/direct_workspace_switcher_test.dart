// A mount, not just its origin, identifies a workspace in the switcher.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Tristate;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/composer_quote.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart';
import 'package:dsh_app/ui/common/app_sheet.dart';
import 'package:dsh_app/ui/remote/direct_host_form.dart';
import 'package:dsh_app/ui/remote/host_switcher.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show ChatHarness, pumpFrames, testApp;
import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';

const _first = DirectHostConfig(id: 'one', name: '开发', baseUri: 'https://example.com/dsh/');
const _second = DirectHostConfig(id: 'two', name: '测试', baseUri: 'https://example.com/dvhf/');

void _seed(List<DirectHostConfig> saved) {
  SharedPreferences.setMockInitialValues({
    HostsController.directPrefsKey: jsonEncode(saved.map((c) => c.toJson()).toList()),
    if (saved.isNotEmpty) ActiveHostController.prefsKey: HostRef.direct(saved.first.id).encode(),
  });
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  List<DirectHostConfig> saved = const [_first, _second],
  bool manage = false,
}) async {
  usePhoneSurface(tester);
  _seed(saved);
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      home: manage
          ? const RemoteScreen()
          : AppBackdrop(
              child: Scaffold(
                body: Builder(
                  builder: (context) => HostChip(onTap: () => showHostSheet(context, onManage: () {})),
                ),
              ),
            ),
      overrides: [
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
        networkKicksProvider.overrideWithValue(const Stream.empty()),
        relayBackendProvider.overrideWithValue(FakeRelayBackend()),
        activeConnectionProvider.overrideWithValue(const AsyncData(null)),
        hostLinkStatusProvider.overrideWith((ref, host) => Stream.value(const HostLinkStatus(HostLinkPhase.connected))),
        localRuntimeProvider.overrideWith(
          () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
        ),
      ],
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  if (!manage) {
    await tester.tap(find.byType(HostChip));
    await tester.pumpAndSettle();
  }
  return container;
}

Future<void> _save(WidgetTester tester, String address) async {
  await tester.enterText(find.byType(TextField).at(1), address);
  await tester.enterText(find.byType(TextField).at(2), 'test-only');
  await tester.tap(find.text(appL10n.commonSave));
  await tester.pumpAndSettle();
}

ChatHarness _chat({String? session}) => ChatHarness(
  session: session,
  extra: [
    secretStoreProvider.overrideWithValue(MemorySecretStore()),
    networkKicksProvider.overrideWithValue(const Stream.empty()),
    relayBackendProvider.overrideWithValue(FakeRelayBackend()),
    hostLinkStatusProvider.overrideWith((ref, host) => Stream.value(const HostLinkStatus(HostLinkPhase.connected))),
  ],
);

void main() {
  testWidgets('narrow chat switches workspaces in place and only leaves the chat for another mount', (tester) async {
    usePhoneSurface(tester);
    tester.view.physicalSize = const Size(320 * 2, 844 * 2);
    final legacy = _first.copyWith(baseUri: 'https://legacy:demo@example.com/dsh/?token=old#fragment');
    _seed([legacy, _second.copyWith(name: legacy.name)]);
    final chat = _chat(session: 'only-on-first');
    await tester.pumpWidget(testApp(ChatScreen(onOpenDrawer: () => fail('opened drawer')), overrides: chat.overrides));
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    final quick = find.byKey(const ValueKey('chat-switch-host'));
    final fresh = find.byKey(const ValueKey('chat-new-chat'));
    expect(container.read(activeHostProvider), const HostRef.direct('one'));
    expect(tester.getSize(quick), const Size.square(44));
    expect(tester.getRect(quick).right, lessThanOrEqualTo(tester.getRect(fresh).left));
    await tester.longPress(quick);
    await pumpFrames(tester);
    expect(find.text('${appL10n.remoteSwitchHost}\n${_first.baseUri}'), findsOneWidget);
    expect(find.byType(HostSheet), findsNothing);
    expect(
      tester.getSemantics(quick),
      matchesSemantics(isButton: true, hasTapAction: true, label: appL10n.remoteSwitchHost, value: _first.baseUri),
    );
    await tester.tap(quick);
    await pumpFrames(tester);
    await tester.tap(find.text(_first.baseUri));
    await pumpFrames(tester);
    expect(find.byType(HostSheet), findsNothing);
    expect(container.read(currentSessionProvider), 'only-on-first');

    await tester.tap(quick);
    await pumpFrames(tester);
    await tester.tap(find.text(_second.baseUri));
    await pumpFrames(tester);
    expect(container.read(activeHostProvider), const HostRef.direct('two'));
    expect(container.read(currentSessionProvider), isNull);
    expect(find.byType(HostSheet), findsNothing);
    expect(find.byType(RemoteScreen), findsNothing);
    expect(fresh, findsNothing);
    expect(tester.getSemantics(quick).value, _second.baseUri);
    final model = find.descendant(of: find.byType(ChatHeader), matching: find.byType(ModelChip));
    expect(tester.getSize(model).width, greaterThanOrEqualTo(ModelChip.compactWidth));
    expect(tester.getRect(model).right, lessThanOrEqualTo(tester.getRect(quick).left));
    await tester.tap(quick);
    await pumpFrames(tester);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('host-row-direct-two'))).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    await tester.tap(find.text(_first.baseUri));
    await pumpFrames(tester);
    expect(container.read(activeHostProvider), const HostRef.direct('one'));
  });

  testWidgets('unsent messages stay on their mount, including new chats and identical session ids', (tester) async {
    usePhoneSurface(tester);
    _seed([_first, _second]);
    final chat = _chat();
    await tester.pumpWidget(testApp(ChatScreen(onOpenDrawer: () {}), overrides: chat.overrides));
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    final input = find.byType(TextField);
    String text() => tester.widget<TextField>(input).controller!.text;
    Future<void> switchTo(DirectHostConfig config) async {
      await tester.tap(find.byKey(const ValueKey('chat-switch-host')));
      await pumpFrames(tester);
      await tester.tap(find.text(config.baseUri));
      await pumpFrames(tester);
      expect(container.read(activeHostProvider), HostRef.direct(config.id));
    }

    chat.picker.files = [
      DraftAttachment.sniff('first.txt', Uint8List.fromList([1, 2, 3])),
    ];
    await tester.tap(find.bySemanticsLabel('添加图片或文件'));
    await pumpFrames(tester);
    await tester.tap(find.text('文件'));
    await pumpFrames(tester);
    expect(find.text('first.txt'), findsOneWidget);
    final firstKey = container.read(chatDraftKeysProvider)(null);
    container.read(composerQuoteProvider.notifier).set(firstKey, 'quote A');
    await tester.enterText(input, 'draft A');
    await switchTo(_second);
    expect(text(), isEmpty);
    expect(find.text('first.txt'), findsNothing);
    expect(find.text('quote A'), findsNothing);
    await tester.enterText(input, 'draft B');
    await switchTo(_first);
    expect(text(), 'draft A');
    expect(find.text('first.txt'), findsOneWidget);
    expect(find.text('quote A'), findsOneWidget);
    final sessions = container.read(currentSessionProvider.notifier);
    sessions.select('same-id');
    await pumpFrames(tester);
    await tester.enterText(input, 'session A');
    await switchTo(_second);
    expect(text(), 'draft B');
    sessions.select('same-id');
    await pumpFrames(tester);
    expect(text(), isEmpty);
    await switchTo(_first);
    expect(text(), 'draft A');
    sessions.select('same-id');
    await pumpFrames(tester);
    expect(text(), 'session A');
    sessions.select(null);
    await pumpFrames(tester);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(container.read(currentSessionProvider), 'new-session');
    expect(chat.controllers['new-session']!.sent, ['> quote A\n\ndraft A']);
    expect(chat.controllers['new-session']!.sentAttachments.single, chat.picker.files);
    expect(container.read(draftStoreProvider).drafts[firstKey], isNull);
    expect(container.read(composerQuoteProvider), isEmpty);
    await switchTo(_second);
    expect(text(), 'draft B');
  });

  testWidgets('late send failure returns to its original workspace even when the client is reused', (tester) async {
    usePhoneSurface(tester);
    _seed([_first, _second]);
    final chat = _chat(session: 'same-id');
    await tester.pumpWidget(testApp(ChatScreen(onOpenDrawer: () {}), overrides: chat.overrides));
    await pumpFrames(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    final input = find.byType(TextField);
    String text() => tester.widget<TextField>(input).controller!.text;
    final sending = Completer<bool>();
    final controller = chat.controllers['same-id']!..sendResult = sending.future;
    await tester.enterText(input, 'only A');
    await pumpFrames(tester);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(controller.sent, ['only A']);
    expect(text(), isEmpty);
    void open(DirectHostConfig config) {
      c.read(activeHostProvider.notifier).select(HostRef.direct(config.id));
      c.read(currentSessionProvider.notifier).select('same-id');
    }

    open(_second);
    await pumpFrames(tester);
    sending.complete(false);
    await pumpFrames(tester);
    expect(text(), isEmpty);
    open(_first);
    await pumpFrames(tester);
    expect(text(), 'only A');
  });

  testWidgets('the sheet lists same-origin workspaces, marks the current one and switches by id', (tester) async {
    final container = await _pump(tester);
    expect(find.text(appL10n.remoteDirectHosts), findsOneWidget);
    expect(find.text(appL10n.remoteManageHosts), findsOneWidget);
    expect(find.text(appL10n.remoteConnectComputer), findsNothing);
    for (final config in [_first, _second]) {
      final row = find.byKey(ValueKey('host-row-direct-${config.id}'));
      expect(find.descendant(of: row, matching: find.text(config.name)), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text(config.baseUri)), findsOneWidget);
      expect(
        tester.getSemantics(row).flagsCollection.isSelected,
        config == _first ? Tristate.isTrue : Tristate.isFalse,
      );
    }
    expect(tester.widgetList<SheetGroup>(find.byType(SheetGroup)).every((group) => group.children.isNotEmpty), isTrue);
    await tester.tap(find.text(_second.baseUri));
    await tester.pumpAndSettle();
    expect(container.read(activeHostProvider), const HostRef.direct('two'));
    expect(find.byType(HostSheet), findsNothing);
  });

  testWidgets('quick add inherits only the origin, saves a sibling and closes the sheet', (tester) async {
    final legacy = _first.copyWith(
      baseUri: 'https://legacy:demo@example.com:8443/dsh/?token=old#fragment',
      basicAuthUser: () => 'legacy',
    );
    final container = await _pump(tester, saved: [legacy]);
    expect(find.text('https://example.com:8443/dsh/'), findsOneWidget);
    expect(find.textContaining('legacy'), findsNothing);
    expect(find.textContaining('token='), findsNothing);
    await tester.tap(find.text(appL10n.remoteDirectAdd));
    await tester.pumpAndSettle();
    final form = tester.widget<DirectHostFormPage>(find.byType(DirectHostFormPage));
    expect(form.existing, isNull);
    expect(form.initialOrigin, 'https://example.com:8443');
    expect(tester.widgetList<TextField>(find.byType(TextField)).map((f) => f.controller!.text), [
      '',
      'https://example.com:8443/',
      '',
      '',
      '',
    ]);
    await _save(tester, '/dvhf/');
    final saved = container.read(hostsProvider).direct;
    expect(saved, hasLength(2));
    expect(saved.last.displayAddress, 'https://example.com:8443/dvhf/');
    expect(container.read(activeHostProvider), HostRef.direct(saved.last.id));
    expect(find.byType(HostSheet), findsNothing);
  });

  testWidgets('invalid legacy addresses allow blank quick add and cancel without switching', (tester) async {
    final container = await _pump(tester, saved: [_first.copyWith(baseUri: 'https://[invalid')]);
    final before = container.read(activeHostProvider);
    expect(container.read(hostsProvider).direct, isEmpty);
    await tester.tap(find.text(appL10n.remoteDirectAdd));
    await tester.pumpAndSettle();
    expect(tester.widget<DirectHostFormPage>(find.byType(DirectHostFormPage)).initialOrigin, isNull);
    await tester.tap(find.byTooltip(appL10n.commonBack));
    await tester.pumpAndSettle();
    expect(find.byType(HostSheet), findsOneWidget);
    expect(container.read(activeHostProvider), before);
  });

  testWidgets('the empty phone switcher offers add without a local host or an empty group', (tester) async {
    await _pump(tester, saved: const []);
    expect(find.textContaining(appL10n.commonThisPhone), findsNothing);
    expect(find.text(appL10n.remoteDirectAdd), findsOneWidget);
    expect(tester.widgetList<SheetGroup>(find.byType(SheetGroup)).every((group) => group.children.isNotEmpty), isTrue);
  });

  testWidgets('managing a direct host shows no relay encryption or phone action; adding preserves selection', (
    tester,
  ) async {
    final http = _first.copyWith(baseUri: 'http://example.com/dsh/?token=old');
    final container = await _pump(tester, saved: [http], manage: true);
    expect(find.text('http://example.com/dsh/'), findsOneWidget);
    expect(find.textContaining('token='), findsNothing);
    expect(find.text(appL10n.remoteConnectedEncrypted), findsNothing);
    expect(find.text(appL10n.remoteSwitchToPhone), findsNothing);
    expect(find.byTooltip(appL10n.remoteDirectEdit), findsOneWidget);
    await tester.tap(find.text(appL10n.remoteDirectAdd));
    await tester.pumpAndSettle();
    await _save(tester, 'http://example.com/dvhf/');
    expect(container.read(hostsProvider).direct, hasLength(2));
    expect(container.read(activeHostProvider), const HostRef.direct('one'));
    await tester.tap(find.text('http://example.com/dvhf/'));
    await tester.pumpAndSettle();
    expect(container.read(activeHostProvider), HostRef.direct(container.read(hostsProvider).direct.last.id));
  });
}
