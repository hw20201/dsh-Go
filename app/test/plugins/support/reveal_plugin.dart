import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Find cards by scrolling the production page; their size is not a test contract.
Future<void> revealPluginWidget(WidgetTester tester, Finder target) async {
  final page = find
      .byWidgetPredicate((widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down)
      .first;
  tester.state<ScrollableState>(page).position.jumpTo(0);
  await tester.pumpAndSettle();
  for (var i = 0; i < 40 && target.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(page, const Offset(0, -160));
    await tester.pumpAndSettle();
  }
  expect(target.hitTestable(), findsWidgets);
}
