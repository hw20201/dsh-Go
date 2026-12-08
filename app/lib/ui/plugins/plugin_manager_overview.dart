import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/plugins_state.dart';
import '../common/capsule_chip.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Updates use the same pinned catalogue as the existing plugin detail page.
bool hasPluginUpdate(PluginBundle bundle, MarketCatalog? catalog) {
  if (!bundle.installed) return false;
  final entry = catalog?.byName[bundle.name];
  return entry != null && marketInstallStatus(entry.plugin, [bundle]) == MarketInstallStatus.updateAvailable;
}

enum InstalledPluginFilter { all, enabled, disabled, problems }

bool pluginHasProblem(PluginBundle bundle, MarketCatalog? catalog) {
  final entry = catalog?.byName[bundle.name];
  return bundle.error != null ||
      (bundle.installed && bundle.availability == 'missing') ||
      (entry != null && marketBlockedInstall(entry, bundle));
}

bool matchesPluginFilter(PluginBundle bundle, InstalledPluginFilter filter, MarketCatalog? catalog) => switch (filter) {
  InstalledPluginFilter.all => true,
  InstalledPluginFilter.enabled => !bundle.isOnDemand && bundle.enabled,
  InstalledPluginFilter.disabled => !bundle.isOnDemand && !bundle.enabled,
  InstalledPluginFilter.problems => pluginHasProblem(bundle, catalog),
};

/// Summary and local filters. Counts describe the full host inventory, not a search result.
class PluginManagerOverview extends StatelessWidget {
  const PluginManagerOverview({
    super.key,
    required this.bundles,
    required this.catalog,
    required this.filter,
    required this.onFilter,
  });

  final List<PluginBundle> bundles;
  final MarketCatalog? catalog;
  final InstalledPluginFilter filter;
  final ValueChanged<InstalledPluginFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final theme = Theme.of(context);
    final present = bundles.where((b) => b.installed || (b.optional && b.availability == 'installation')).toList();
    final installed = present.length;
    final enabled = present.where((b) => b.enabled).length;
    final updates = bundles.where((b) => hasPluginUpdate(b, catalog)).length;
    final labels = <InstalledPluginFilter, String>{
      InstalledPluginFilter.all: l10n.pluginsAll,
      InstalledPluginFilter.enabled: l10n.pluginsEnabled,
      InstalledPluginFilter.disabled: l10n.pluginsManagerDisabled,
      InstalledPluginFilter.problems: l10n.pluginsManagerProblems,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Wrap(
                spacing: 24,
                runSpacing: 12,
                children: [
                  for (final (value, label, icon) in [
                    (installed, l10n.commonInstalled, AppIcons.plugin),
                    (enabled, l10n.pluginsEnabled, AppIcons.success),
                    (catalog == null ? '—' : '$updates', l10n.pluginsManagerUpdates, AppIcons.checkUpdate),
                  ])
                    Semantics(
                      label: '$label $value',
                      excludeSemantics: true,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 17, color: colors.textTertiary),
                          const SizedBox(width: 7),
                          Text('$value', style: AppType.tabular(theme.textTheme.titleLarge!)),
                          const SizedBox(width: 5),
                          Text(
                            label,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final option in InstalledPluginFilter.values)
                CapsuleChoiceChip(
                  label: labels[option]!,
                  selected: filter == option,
                  onSelected: () => onFilter(option),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
