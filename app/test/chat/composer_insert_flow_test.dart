// The chat screen takes a word handed over by another page (技能 ›
// 「在对话里用」 / 「新对话里用」): into the right composer, at the caret,
// focused, with a short confirmation that stays clear of the composer. A
// picked skill always goes out as a message, never as a look-alike command.

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/composer_toast.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/phone/phone_skill_detail_page.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../phone/support.dart' as phone;
import 'support/harness.dart';

Future<ProviderContainer> _pump(WidgetTester tester, ChatHarness harness) async {
  usePhoneView(tester);
  mockClipboard(tester);
  await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
  await pumpFrames(tester);
  return ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
}

TextEditingController _field(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).controller!;

bool _focused(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;

void main() {
  setUpAll(loadTestFonts);

  testWidgets('this conversation: at the caret, focused, confirmed', (tester) async {
    final container = await _pump(tester, ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)}));
    await tester.enterText(find.byType(TextField), '总结这个文件');
    _field(tester).selection = const TextSelection.collapsed(offset: 2);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    await pumpFrames(tester, 14);

    expect(_field(tester).text, '总结 /pdf 这个文件');
    expect(_field(tester).selection, const TextSelection.collapsed(offset: 8));
    expect(_focused(tester), isTrue);
    expect(container.read(composerInsertProvider), isNull, reason: 'taken once');
    expect(container.read(currentSessionProvider), 's1');

    // The confirmation floats above the composer, not over it: measured for
    // the keyboard that the focus brings up, a little higher until then.
    expect(find.text(composerInsertedText), findsOneWidget);
    double gap() =>
        tester.getRect(find.byType(Composer)).top -
        tester.getRect(find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first).bottom;
    expect(gap(), moreOrLessEquals(composerToastGap + 8, epsilon: 1));

    tester.view.padding = const FakeViewPadding(top: 48);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.resetViewInsets);
    await pumpFrames(tester, 3);
    expect(gap(), moreOrLessEquals(composerToastGap, epsilon: 1));
  });

  testWidgets('a skill that adds lines: the confirmation clears the grown composer', (tester) async {
    final container = await _pump(tester, ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)}));
    await tester.enterText(find.byType(TextField), '一段很长的话' * 12);
    await tester.pump();
    await pumpFrames(tester, 14);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    final before = tester.getRect(find.byType(Composer)).height;

    container
        .read(composerInsertProvider.notifier)
        .request(ComposerInsert.skill('一个名字很长很长很长很长的技能' * 4, sessionId: 's1'));
    // Measure after the composer settles, before the brief confirmation expires.
    await pumpFrames(tester, 10);

    expect(tester.getRect(find.byType(Composer)).height, greaterThan(before), reason: 'the insert did add a line');
    final toast = tester.getRect(find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first);
    expect(tester.getRect(find.byType(Composer)).top - toast.bottom, greaterThanOrEqualTo(composerToastGap - 1));
  });

  testWidgets('a new conversation: the open one keeps its draft', (tester) async {
    final container = await _pump(tester, ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)}));
    await tester.enterText(find.byType(TextField), '还没发的话');
    await tester.pump();

    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: null));
    await pumpFrames(tester, 6);

    expect(container.read(currentSessionProvider), isNull);
    expect(find.byType(ChatEmptyState), findsOneWidget);
    expect(_field(tester).text, '/pdf ');
    expect(_focused(tester), isTrue);
    expect(container.read(draftStoreProvider).drafts['s1']?.text, '还没发的话');
  });

  for (final origin in [const HostRef.ssh('lab'), const HostRef.relay('other-device'), const HostRef.direct('server')]) {
    testWidgets('a managed phone skill opens a new composer on the selected ${origin.kind} host', (tester) async {
      const name = 'phone-read-catalog';
      final native = phone.FakePhoneNative();
      native.skills[name] = {
        'name': name, 'display': 'Read catalog', 'description': 'Read items', 'whenToUse': 'When browsing',
        'apps': ['example.catalog'], 'source': 'learned', 'state': 'active', 'uses': 1, 'recent': ['ok'],
        'updatedAt': 100, 'history': <int>[],
        'sections': {for (final k in ['entry', 'steps', 'pitfalls', 'success', 'handoff']) k: 'Check the list.'},
      };
      native.install();
      final harness = ChatHarness(
        session: 'prior',
        created: 'fresh',
        states: {'prior': const ChatState(loading: false)},
        extra: [activeHostProvider.overrideWith(() => _FixedHost(origin))],
      );
      final container = await _pump(tester, harness);
      tester.view.physicalSize = const Size(780, 4200);
      await pumpFrames(tester, 3);
      await tester.enterText(find.byType(TextField), 'Unsent note in the original chat');
      FocusManager.instance.primaryFocus?.unfocus();
      await pumpFrames(tester, 3);
      final context = tester.element(find.byType(ChatScreen));
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PhoneSkillDetailPage(name: name)));
      await pumpFrames(tester, 12);
      final use = find.byKey(const ValueKey('phone-skill-use'));
      await tester.ensureVisible(use);
      await tester.tap(use);
      await pumpFrames(tester, 12);
      expect(container.read(activeHostProvider), origin);
      expect(container.read(currentSessionProvider), isNull);
      expect(container.read(draftStoreProvider).drafts['prior']?.text, 'Unsent note in the original chat');
      expect(_field(tester).text, '/$name ');
      expect(harness.sessions.creates, 0);
      await tester.tap(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 6);
      expect(harness.sessions.creates, 1);
      expect(harness.controllers['fresh']!.sent, ['/$name']);
    });
  }

  testWidgets('asked before the chat was built', (tester) async {
    usePhoneView(tester);
    final harness = ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)});
    final show = ValueNotifier(false);
    addTearDown(show.dispose);
    await tester.pumpWidget(
      testApp(
        ValueListenableBuilder<bool>(
          valueListenable: show,
          builder: (_, on, _) => on ? const ChatScreen() : const SizedBox(),
        ),
        overrides: harness.overrides,
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(SizedBox).first));
    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    show.value = true;
    await pumpFrames(tester, 6);
    expect(_field(tester).text, '/pdf ');
    expect(container.read(composerInsertProvider), isNull);
  });

  testWidgets('a picked skill goes out as a message in a new chat', (tester) async {
    // `go` is the start of the host command `goal`: typed by hand, a bare
    // `/go` would pick that command; picked from 技能 it is the skill.
    final harness = ChatHarness(created: 'fresh');
    final container = await _pump(tester, harness);
    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('go', sessionId: null));
    await pumpFrames(tester, 4);
    expect(_field(tester).text, '/go ');

    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester, 4);
    expect(harness.sessions.creates, 1);
    expect(harness.controllers['fresh']!.sent, ['/go']);
    expect(harness.controllers['fresh']!.commandLines, isEmpty);
  });

  testWidgets('a remote host keeps its empty state and composer', (tester) async {
    usePhoneView(tester);
    final harness = ChatHarness();
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [...harness.overrides, activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('box')))],
      ),
    );
    await pumpFrames(tester, 8);
    expect(find.byType(ChatEmptyState), findsOneWidget);
    expect(find.byType(Composer), findsOneWidget);
  });
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this.host);
  final HostRef host;
  @override
  HostRef build() => host;
}
