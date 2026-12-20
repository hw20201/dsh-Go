// First run, 「想让 DSH Go 帮你做哪些事」: what DSH Go should do, by feature
// (docs: lib/state/access_state.dart). Nothing is picked to begin with; 跳过
// leaves everything as it is.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/access_state.dart';
import '../../state/android_features.dart';
import '../../state/slim_mode_state.dart';
import '../../state/system_actions_state.dart';
import '../common/risk_notice.dart';
import '../phone/phone_disclosure_sheet.dart';
import '../onboarding/onboarding_scaffold.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import 'access_widgets.dart';

/// ```
///   ▣  想让 DSH Go 帮你做哪些事
///      选好后逐项开启
///   ╭──────────────────────────────────╮
///   │ ▢ 读写手机里的文件            ☐  │
///   │   需要文件访问权限                │
///   │ ▢ 桌宠与悬浮窗               ☐  │
///   │ ▢ 手机操控                   ☐  │
///   │ ▢ 后台持续运行               ☐  │
///   │ ▢ 语音输入                   ☐  │
///   │   需要麦克风权限                  │
///   │   离线识别，需下载约 241 MB 语音模型 │
///   ╰──────────────────────────────────╯
///   (             开启所选             )
///                 跳过
/// ```
///
/// Picking 手机操控 shows its disclosure and then asks how it confirms
/// (关键步骤先问我 / 全程自动), and 读写手机里的文件 what AI may then do, right
/// there, the way their switches in settings do; declining either leaves the
/// box empty. HarmonyOS lists fewer ([accessFeaturesFor]); its 系统操作 shows the
/// same disclosure, with no 确认方式 to choose (it follows the permission page),
/// and its voice input has nothing to download.
class AccessPickPage extends ConsumerStatefulWidget {
  const AccessPickPage({super.key, required this.onPicked, required this.onSkip});

  final void Function(Set<AccessFeature> features) onPicked;
  final VoidCallback onSkip;

  @override
  ConsumerState<AccessPickPage> createState() => _AccessPickPageState();
}

class _AccessPickPageState extends ConsumerState<AccessPickPage> {
  final _picked = <AccessFeature>{};
  bool _asking = false;

  Future<void> _toggle(AccessFeature feature) async {
    if (_asking) return;
    if (_picked.contains(feature)) {
      return setState(() => _picked.remove(feature));
    }
    _asking = true;
    try {
      final bool ok;
      if (feature == AccessFeature.systemActions) {
        ok = await _systemActionsDisclosure();
      } else if (feature == AccessFeature.files) {
        ok = await confirmRisk(context, RiskNotices.phoneFilesFirstRun);
      } else {
        ok = true;
      }
      if (ok && mounted) setState(() => _picked.add(feature));
    } finally {
      _asking = false;
    }
  }

  Future<bool> _systemActionsDisclosure() async {
    if (ref.read(systemActionsProvider).disclosureAccepted) return true;
    if (!await showPhoneDisclosure(context, harmony: true)) return false;
    await ref.read(systemActionsProvider.notifier).acceptDisclosure();
    return true;
  }

  /// 关键步骤先问我 / 全程自动, every time 手机操控 is picked: closed without
  /// one, the box stays empty.
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final os = ref.watch(operatingSystemProvider);
    // The pet put away by 精简模式 a step before: nothing to ask for it.
    final pets = ref.watch(slimModeProvider.select((s) => s.shows(SlimFeature.pets)));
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
              if (pets || feature != AccessFeature.pet)
                AccessFeatureRow(
                  feature: feature,
                  selected: _picked.contains(feature),
                  onTap: () => unawaited(_toggle(feature)),
                  lines: const [],
                ),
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
