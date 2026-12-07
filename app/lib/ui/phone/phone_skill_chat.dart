import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Return to the current host's chat before inserting a phone skill.
void openPhoneSkillChat(BuildContext context, void Function(ProviderContainer) open) {
  if (ModalRoute.of(context)?.isCurrent != true) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final navigator = Navigator.of(context);
  navigator.popUntil((route) => route.isFirst);
  open(container);
}
