import 'package:dsh_app/state/usage_state.dart';
import 'package:dsh_app/ui/chat/usage_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final sheet in [true, false]) {
    testWidgets('context usage keeps values and labels aligned (sheet: $sheet)', (tester) async {
      Future<void> show(SessionUsage usage) async {
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: SingleChildScrollView(
                child: SessionUsageSections(usage: usage, sheet: sheet),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(
        const SessionUsage(pressureTokens: 840, projectedTokens: 400, contextWindow: 1000, messageTokens: 300),
      );
      expect(find.text('预计下次请求'), findsOneWidget);
      expect(find.text('40%'), findsOneWidget);
      expect(find.text('400 / 1K'), findsOneWidget);
      expect(find.text('累计输入'), findsOneWidget);

      await show(const SessionUsage(pressureTokens: 840, contextWindow: 1000));
      expect(find.text('上次请求'), findsOneWidget);
      expect(find.text('84%'), findsOneWidget);
      expect(find.text('840 / 1K'), findsOneWidget);

      await show(const SessionUsage(contextWindow: 1000));
      expect(find.text('0%'), findsNothing);
      expect(find.text('0 / 1K'), findsNothing);
    });
  }

  for (final (width, scale) in [(330.0, 1.0), (280.0, 1.0), (330.0, 1.6), (280.0, 2.0)]) {
    testWidgets('session token statistics fit at ${width}dp with ${scale}x text', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: SessionUsageSections(
                    usage: const SessionUsage(uncachedInput: 5035400, cacheRead: 9774600, output: 62100),
                    speed: '84',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      try {
        final values = ['14.81M', '62.1K', '66%', '84'];
        final rects = [for (final value in values) tester.getRect(find.text(value, findRichText: true))];
        for (final value in values) {
          expect(
            tester.renderObject<RenderParagraph>(find.text(value, findRichText: true)).didExceedMaxLines,
            isFalse,
            reason: '$value must remain fully visible at narrow width and ${scale}x text',
          );
        }
        for (var first = 0; first < rects.length; first++) {
          for (var second = first + 1; second < rects.length; second++) {
            final a = rects[first];
            final b = rects[second];
            expect(
              a.right <= b.left || b.right <= a.left || a.bottom <= b.top || b.bottom <= a.top,
              isTrue,
              reason: '${values[first]} and ${values[second]} must not overlap at ${width}dp / ${scale}x',
            );
          }
        }
        if (width == 330 && scale == 1.0) {
          expect(rects[0].top, closeTo(rects[1].top, 0.5), reason: 'the 330dp panel should use two columns');
          expect(rects[2].top, greaterThan(rects[0].top), reason: 'the last two statistics should wrap to row two');
          expect(rects[3].top, closeTo(rects[2].top, 0.5));
        }
        if (width == 280 && scale == 2.0) {
          expect(rects[1].top, greaterThan(rects[0].top), reason: 'large text should use one column when needed');
        }

        for (final (value, label) in [
          ('14.81M', '累计输入'),
          ('62.1K', '输出'),
          ('66%', '缓存命中'),
          ('84', 'tokens/秒'),
        ]) {
          final valueRect = tester.getRect(find.text(value, findRichText: true));
          final labelRect = tester.getRect(find.text(label));
          expect(labelRect.top, greaterThan(valueRect.top), reason: '$label remains attached below $value');
          expect(find.bySemanticsLabel('$label: $value'), findsOneWidget);
        }
      } finally {
        semantics.dispose();
      }
    });
  }
}
