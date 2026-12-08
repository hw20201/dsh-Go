import 'package:dsh_app/state/agents_state.dart';
import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_app/ui/session/session_detail_page.dart';
import 'package:dsh_app/ui/session/conversation_overview.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

class _Panels extends SessionPanelsController {
  _Panels(super.sessionId);

  @override
  SessionPanels build() => SessionPanels.empty;
}

void main() {
  Future<void> pumpPage(WidgetTester tester, {required bool fromSubagents}) async {
    usePhoneView(tester);
    final harness = ChatHarness(session: 's1', connected: false);
    await tester.pumpWidget(
      testApp(
        fromSubagents
            ? const SessionDetailPage(sessionId: 's1', initialTab: SessionTab.subagents)
            : const SessionDetailPage(sessionId: 's1'),
        overrides: [
          ...harness.overrides,
          subagentLineageProvider.overrideWith((ref, sessionId) => const []),
          sessionPanelsProvider.overrideWith2(_Panels.new),
        ],
      ),
    );
    await pumpFrames(tester, 6);
  }

  testWidgets('子代理入口在没有派活记录时选中子代理并显示空状态', (tester) async {
    await pumpPage(tester, fromSubagents: true);
    final tabs = tester.widget<GlassSegments>(find.byType(GlassSegments));
    expect(tabs.labels, contains('子代理'));
    expect(tabs.labels[tabs.controller.index], '子代理');
    expect(find.byType(SubagentsTab), findsOneWidget);
    expect(find.text('没有派出子代理'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('会话信息默认概览且无派活记录时仍可进入六类工作信息', (tester) async {
    await pumpPage(tester, fromSubagents: false);
    final tabs = tester.widget<GlassSegments>(find.byType(GlassSegments));
    expect(tabs.labels, containsAll(['文件', '改动', '进度', '上下文', '子代理', '后台']));
    expect(tabs.labels[tabs.controller.index], '信息');
    expect(find.byType(ConversationOverview), findsOneWidget);
    expect(find.text('没有派出子代理'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
