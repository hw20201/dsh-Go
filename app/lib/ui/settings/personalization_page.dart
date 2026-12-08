// Host agent presets define the working style of new remote sessions.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../features/agent_presets_page.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

class PersonalizationPage extends ConsumerWidget {
  const PersonalizationPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppPage.list(
    title: context.l10n.hubPersonalization,
    children: [
      SettingsSection(
        title: context.l10n.hubPersonalizationWorkStyle,
        children: [
          SettingsTile(
            spot: SettingsIndex.entry(SettingsPageId.agentPresets),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AgentPresetsPage())),
          ),
        ],
      ),
    ],
  );
}
