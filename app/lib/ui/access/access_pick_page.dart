// First run, 「想让 DSH Go 帮你做哪些事」: what DSH Go should do, by feature
// (docs: lib/state/access_state.dart). Nothing is picked to begin with; 跳过
// leaves everything as it is.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/access_state.dart';
import '../../state/android_features.dart';
import '../onboarding/onboarding_scaffold.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import 'access_widgets.dart';

/// Choose the features to enable during first run.
class AccessPickPage extends ConsumerStatefulWidget {
  const AccessPickPage({super.key, required this.onPicked, required this.onSkip});

  final ValueChanged<Set<AccessFeature>> onPicked;
  final VoidCallback onSkip;

  @override
  ConsumerState<AccessPickPage> createState() => _AccessPickPageState();
}

class _AccessPickPageState extends ConsumerState<AccessPickPage> {
  final _picked = <AccessFeature>{};
  void _toggle(AccessFeature feature) => setState(() {
    if (!_picked.add(feature)) _picked.remove(feature);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final os = ref.watch(operatingSystemProvider);
    return OnboardingScaffold(
      children: [
        const Spacer(),
        OnboardingHeader(icon: AppIcons.systemAccess, title: l10n.accessPickTitle, message: l10n.accessPickMessage),
        const SizedBox(height: 28),
        SettingsSection(
          key: const ValueKey('access-pick-card'),
          margin: EdgeInsets.zero,
          children: [
            for (final feature in accessFeaturesFor(os))
              AccessFeatureRow(feature: feature, selected: _picked.contains(feature), onTap: () => _toggle(feature)),
          ],
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        AccessActions(
          primary: l10n.accessPickConfirm,
          onPrimary: _picked.isEmpty ? null : () => widget.onPicked({..._picked}),
          secondary: [(l10n.accessSkip, widget.onSkip)],
        ),
      ],
    );
  }
}
