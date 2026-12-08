import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/android_features.dart';
import '../../runtime/runtime_state.dart' show batteryExemptProvider;
import '../../state/ask_ai.dart' show askAiAvailableProvider;
import '../../state/connection_state.dart';
import '../../state/easter_egg_state.dart';
import '../../state/engine_settings_state.dart';
import '../../state/features_state.dart';
import '../../state/hosts_state.dart';
import '../../state/plugins_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../../state/update_state.dart';
import '../account/account_page.dart';
import '../common/ask_ai.dart';
import '../common/overview_card.dart';
import '../common/search_capsule.dart';
import '../engine_settings/engine_settings_hub.dart';
import '../engine_settings/web_search_page.dart';
import 'media_settings_page.dart';
import 'stargazer_plaque.dart' show StargazerHubPill;
import '../features/feature_format.dart' show permissionName;
import '../features/permission_page.dart';
import '../pets/pet_settings_page.dart';
import '../plugins/plugins_screen.dart';
import '../plugins/seats/plugin_settings_tiles.dart';
import '../plugins/seats/seat_probe.dart';
import '../providers/providers_page.dart';
import '../remote/host_status.dart';
import '../remote/remote_screen.dart';
import '../shell/brand_mark.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../update/update_tiles.dart' show UpdateBadge;
import 'about_page.dart';
import 'appearance/appearance_page.dart';
import 'background_guide_page.dart';
import 'diagnostics_page.dart';
import 'interface_page.dart';
import 'language_tile.dart';
import 'notification_settings.dart';
import 'performance_page.dart';
import 'personalization_page.dart';
import 'privacy_page.dart';
import 'search/settings_search_page.dart';
import 'settings_widgets.dart';
import 'system_access_page.dart';
import 'voice_settings_page.dart';

/// One hue per group on the hub: rows of a group share it.
abstract final class SettingsHues {
  static const work = 6;
  static const preferences = 1;
  static const maintenance = 7;
}

/// Remote work, preferences, and maintenance share the search index
/// for titles, breadcrumbs and deep links.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(settingsProvider);
    final colors = DshColors.of(context);
    final notifier = ref.read(settingsProvider.notifier);
    final android = ref.watch(androidSystemFeaturesProvider);
    final host = ref.watch(activeHostProvider);
    Widget? text(String? value, {Color? color}) =>
        value == null ? null : Text(value, style: color == null ? null : TextStyle(color: color));

    // AI.
    final permission = _permissionValue(ref);
    // 能力.
    final plugins = ref.watch(installedPluginsProvider.select((s) => s.value?.length));
    // Read only once the host's settings are at hand: the hub asks for nothing.
    final search = ref.exists(engineSettingsProvider) ? ref.watch(engineSettingsProvider).value : null;
    final newApi = search == null
        ? null
        : search.valueOf(const FieldRef(WebSearchSettingsPage.webNs, ['searchProvider'])) == 'deepseek-search-api';
    // 通用. HarmonyOS has no battery exemption to report.
    final exempt = android ? ref.watch(batteryExemptProvider).value : null;
    // 主机.
    final savedHosts = ref.watch(hostsProvider.select((s) => s.ssh.length + s.direct.length));
    final hostName = ref.watch(hostNameProvider(host)) ?? l10n.commonRemoteHost;
    // 帮助与关于.
    final update = ref.watch(appUpdateProvider);
    final newVersion = update.hasUpdate && !update.isSkipped;

    final page = AppPage.list(
      title: l10n.commonSettings,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SearchCapsuleButton(
            key: const ValueKey('settings-search'),
            hint: l10n.searchSettingsHint,
            onTap: () => Navigator.of(context).push(SettingsSearchPage.route()),
          ),
        ),
        const SettingsOverview(),
        SettingsSection(
          key: const ValueKey('settings-group-work'),
          title: l10n.hubGroupWork,
          children: [
            SettingsTile(
              icon: AppIcons.remoteHosts,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.remote),
              value: savedHosts == 0 ? null : Text(l10n.hubValueHosts(savedHosts)),
              onTap: () => _push(context, const RemoteScreen()),
            ),
            SettingsTile(
              icon: AppIcons.configure,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.engineParams),
              value: Text(hostName),
              onTap: () => _push(context, const EngineSettingsHubPage()),
            ),
            SettingsTile(
              icon: AppIcons.providers,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.models),
              onTap: () => _push(context, const ProvidersPage()),
            ),
            SettingsTile(
              icon: AppIcons.permissions,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.permission),
              value: text(permission?.$1, color: permission?.$2 == true ? colors.warning : null),
              onTap: () => _push(context, PermissionPage(sessionId: ref.read(currentSessionProvider))),
            ),
            SettingsTile(
              icon: AppIcons.profile,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.personalization),
              onTap: () => _push(context, const PersonalizationPage()),
            ),
            SettingsTile(
              icon: AppIcons.apiKey,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.account),
              onTap: () => _push(context, const AccountPage()),
            ),
            SettingsTile(
              icon: AppIcons.webSearch,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.webSearch),
              value: text(newApi == null ? null : (newApi ? l10n.engineSearchNewApiBadge : l10n.commonDefault)),
              onTap: () => _push(context, const WebSearchSettingsPage()),
            ),
            SettingsTile(
              icon: AppIcons.generateMedia,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.media),
              onTap: () => _push(context, const MediaSettingsPage()),
            ),
            SettingsTile(
              icon: AppIcons.plugin,
              tint: SettingsHues.work,
              spot: SettingsIndex.entry(SettingsPageId.plugins),
              value: plugins == null || plugins == 0
                  ? null
                  : Text(
                      l10n.hubValuePlugins(plugins),
                      style: AppType.tabular(Theme.of(context).textTheme.bodyMedium!),
                    ),
              onTap: () => _push(context, const PluginsScreen()),
            ),
            // The plugins' own settings sections, when the host has any.
            ...pluginSettingsTiles(ref, tint: SettingsHues.work),
          ],
        ),
        SettingsSection(
          key: const ValueKey('settings-group-preferences'),
          title: l10n.hubGroupPreferences,
          children: [
            const AppearanceEntryTile(tint: SettingsHues.preferences),
            SettingsSegmentTile<double>(
              icon: AppIcons.textSize,
              tint: SettingsHues.preferences,
              spot: Spots.chatTextSize,
              segments: [for (final (scale, label) in chatTextScales) PillSegment(scale, label)],
              selected: settings.chatTextScale,
              onChanged: (scale) => unawaited(notifier.setChatTextScale(scale)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.foldTurns,
              tint: SettingsHues.preferences,
              spot: Spots.foldTurns,
              value: settings.foldCompletedTurns,
              onChanged: (v) => unawaited(notifier.setFoldCompletedTurns(v)),
            ),
            const PetEntryTile(tint: SettingsHues.preferences),
            SettingsTile(
              icon: AppIcons.swap,
              tint: SettingsHues.preferences,
              spot: SettingsIndex.entry(SettingsPageId.interface),
              onTap: () => _push(context, const InterfacePage()),
            ),
            const LanguageSettingsTile(tint: SettingsHues.preferences),
            const NotificationSettingsTile(tint: SettingsHues.preferences),
            const VoiceSettingsTile(tint: SettingsHues.preferences),
            const PerformanceSettingsTile(tint: SettingsHues.preferences),
          ],
        ),
        SettingsSection(
          key: const ValueKey('settings-group-maintenance'),
          title: l10n.hubGroupMaintenance,
          children: [
            SettingsTile(
              icon: AppIcons.keepAlive,
              tint: SettingsHues.maintenance,
              spot: SettingsIndex.entry(SettingsPageId.background),
              value: text(
                exempt == null ? null : (exempt ? l10n.hubValueAllowed : l10n.hubValueNeedsSetup),
                color: exempt == false ? colors.warning : null,
              ),
              onTap: () => _push(context, const BackgroundGuidePage()),
            ),
            SettingsTile(
              icon: AppIcons.systemAccess,
              tint: SettingsHues.maintenance,
              spot: SettingsIndex.entry(SettingsPageId.systemAccess),
              onTap: () => _push(context, const SystemAccessPage()),
            ),
            SettingsTile(
              icon: AppIcons.privacy,
              tint: SettingsHues.maintenance,
              spot: SettingsIndex.entry(SettingsPageId.privacy),
              onTap: () => _push(context, const PrivacyPage()),
            ),
            if (ref.watch(askAiAvailableProvider))
              SettingsTile(
                key: const ValueKey('settings-ask-ai'),
                icon: AppIcons.askAi,
                tint: SettingsHues.maintenance,
                spot: Spots.askAi,
                value: Text(l10n.askAiTooltip),
                onTap: () => unawaited(askAi(context, AskAiTopic.overview)),
              ),
            SettingsTile(
              icon: AppIcons.diagnostics,
              tint: SettingsHues.maintenance,
              spot: SettingsIndex.entry(SettingsPageId.diagnostics),
              onTap: () => _push(context, const DiagnosticsPage()),
            ),
            SettingsTile(
              icon: AppIcons.info,
              tint: SettingsHues.maintenance,
              spot: SettingsIndex.entry(SettingsPageId.about),
              value: newVersion
                  ? UpdateBadge(l10n.hubAboutNewVersion)
                  : ref.watch(easterEggProvider.select((s) => s.isStargazer))
                  ? StargazerHubPill(version: update.current.name)
                  : Text(update.current.name, style: AppType.tabular(Theme.of(context).textTheme.bodyMedium!)),
              onTap: () => _push(context, const AboutPage()),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Center(child: BrandMark(size: 18, color: colors.textDisabled)),
        ),
      ],
    );
    // Reads which plugins sit where when the engine hasn't said yet; outside
    // the list, so it is built at once and never part of its layout.
    return Stack(
      fit: StackFit.expand,
      children: [
        page,
        const Positioned(left: 0, top: 0, child: SeatProbe()),
      ],
    );
  }

  /// 权限's value: the default for new conversations, and whether it is one
  /// that stops asking (shown in the warning colour).
  (String, bool)? _permissionValue(WidgetRef ref) {
    if (ref.watch(activeConnectionProvider).value == null) return null;
    final state = ref.watch(permissionStateProvider(null)).value;
    final value = state?.hostDefault;
    if (state == null || value == null || state.invalidDefault) return null;
    final name = state.options.where((o) => o.value == value).firstOrNull?.name;
    return (permissionName(value, name), value == 'danger-full-access' || value == 'auto');
  }
}

/// The active remote host is the context for every work setting below it.
class SettingsOverview extends ConsumerWidget {
  const SettingsOverview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final host = ref.watch(activeHostProvider);
    final selected = !host.isLocal;
    final name = selected ? ref.watch(hostNameProvider(host)) ?? l10n.commonRemoteHost : l10n.remoteConnectComputer;
    final link = selected
        ? HostStatusView.ofLink(ref.watch(hostLinkStatusProvider(host)).value ?? HostLinkStatus.idle)
        : null;
    final subtitle = link == null ? l10n.catalogRemoteSummary : link.label;
    return OverviewCard(
      leading: OverviewGlyph(
        selected ? hostKindIcon(host.kind) : AppIcons.remoteHosts,
        tint: selected ? hostKindTint(host.kind) : SettingsHues.work,
      ),
      title: Text(name),
      subtitle: Text(subtitle),
      semanticLabel: l10n.hubSettingsHostSemantics(name, subtitle),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RemoteScreen())),
    );
  }
}
