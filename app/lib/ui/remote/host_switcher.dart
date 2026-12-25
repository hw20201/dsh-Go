import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../l10n/l10n.dart';
import '../../state/computers_state.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../common/status_chip.dart';
import '../hive/hive_entry.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_backend_section.dart';
import 'direct_host_form.dart';
import 'host_key_dialog.dart';
import 'host_status.dart';
import 'remote_screen.dart' show RemoteScreen;

/// Drawer-header chip with the current host and its connection status.
class HostChip extends ConsumerWidget {
  const HostChip({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final host = ref.watch(activeHostProvider);
    final name = ref.watch(hostNameProvider(host)) ?? l10n.commonRemoteHost;
    final view = watchHostStatus(ref, host);
    return Semantics(
      button: true,
      onTap: onTap,
      label: l10n.remoteHostSwitcherSemantics(name, view.label),
      child: ExcludeSemantics(
        child: GlassSurface(
          tier: GlassTier.pill,
          stadium: true,
          onTap: onTap,
          padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedStatusDot(tone: view.tone, size: 7),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  '$name · ${view.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ),
              const SizedBox(width: 2),
              Icon(AppIcons.dropdown, size: 16, color: DshColors.of(context).textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// Same-site workspaces can share a display name. Long-press to check the
/// current mount without taking more space from the chat title.
class HeaderHostKey extends ConsumerWidget {
  const HeaderHostKey({super.key, required this.style, required this.gap});

  final GlassStyle? style;
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(hostsProvider.select((s) => s.direct.isNotEmpty))) return const SizedBox.shrink();
    final active = ref.watch(activeHostProvider);
    final address = active.kind == HostKind.direct
        ? ref.watch(hostsProvider.select((s) => s.directById(active.id)?.displayAddress))
        : null;
    final label = context.l10n.remoteSwitchHost;
    void open() => showHostSheet(context);
    return Padding(
      padding: EdgeInsets.only(left: gap),
      child: SizedBox.square(
        dimension: 44,
        child: Semantics(
          key: const ValueKey('chat-switch-host'),
          button: true,
          label: label,
          value: address,
          onTap: open,
          excludeSemantics: true,
          child: GlassSurface(
            tier: GlassTier.chrome,
            style: style,
            circle: true,
            grouped: true,
            onTap: open,
            child: Tooltip(
              message: address == null ? label : '$label\n$address',
              child: Center(child: Icon(AppIcons.swap, size: 21, color: Theme.of(context).colorScheme.onSurface)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Picking a workspace or computer makes it active. [onManage] opens the remote page.
Future<void> showHostSheet(BuildContext context, {VoidCallback? onManage}) {
  unawaited(ProviderScope.containerOf(context, listen: false).read(hostsProvider.notifier).ready);
  final navigator = Navigator.of(context);
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => HostSheet(
      onManage: onManage ?? () => navigator.push(MaterialPageRoute<void>(builder: (_) => const RemoteScreen())),
    ),
  );
}

class HostSheet extends ConsumerWidget {
  const HostSheet({super.key, required this.onManage});

  final VoidCallback onManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final active = ref.watch(activeHostProvider);
    final direct = ref.watch(hostsProvider.select((s) => s.direct));
    final ssh = ref.watch(hostsProvider.select((s) => s.ssh));
    final computers = ref.watch(computersProvider.select((s) => s.computers));
    final onThisComputer = ref.watch(thisHostPlaceProvider) != null;
    final account = ref.watch(relayAccountProvider).value;
    final relayHosts = account?.signedIn == true ? account!.hosts : const <RelayHost>[];
    final hasOtherHosts = onThisComputer || computers.isNotEmpty || ssh.isNotEmpty || relayHosts.isNotEmpty;
    final hasHosts = direct.isNotEmpty || hasOtherHosts;
    const margin = EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12);

    Future<void> pick(HostRef host) async {
      if (host == active) {
        Navigator.of(context).pop();
        return;
      }
      final navigator = Navigator.of(context);
      final ok = await activateHost(context, ref, host);
      if (ok && navigator.mounted) navigator.pop();
    }

    Future<void> addDirect() async {
      final origin = active.kind == HostKind.direct ? ref.read(hostsProvider).directById(active.id)?.origin : null;
      final saved = await Navigator.of(context)
          .push<DirectHostConfig>(MaterialPageRoute(builder: (_) => DirectHostFormPage(initialOrigin: origin)));
      if (saved != null && context.mounted) await pick(HostRef.direct(saved.id));
    }

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.remoteSwitchHost),
              SheetGroup(
                title: l10n.remoteDirectHosts,
                margin: margin,
                children: [
                  SettingsTile(
                    icon: AppIcons.add,
                    tint: hostKindTint(HostKind.direct),
                    title: l10n.remoteDirectAdd,
                    subtitle: direct.isEmpty ? l10n.remoteDirectHostsIntro : null,
                    onTap: () => unawaited(addDirect()),
                  ),
                  for (final config in direct)
                    _HostRow(
                      host: HostRef.direct(config.id),
                      title: config.name,
                      subtitle: config.displayAddress,
                      active: active == HostRef.direct(config.id),
                      onTap: () => pick(HostRef.direct(config.id)),
                    ),
                ],
              ),
              if (hasOtherHosts)
                SheetGroup(
                  margin: margin,
                  children: [
                    if (onThisComputer)
                      _HostRow(
                        host: HostRef.thisComputer,
                        title: l10n.computerThisComputer,
                        subtitle: '',
                        active: active.isThisComputer,
                        onTap: () => pick(HostRef.thisComputer),
                      ),
                    for (final c in computers)
                      _HostRow(
                        host: HostRef.computer(c.id),
                        title: c.name,
                        subtitle: c.addresses.firstOrNull ?? '',
                        active: active == HostRef.computer(c.id),
                        onTap: () => pick(HostRef.computer(c.id)),
                      ),
                    for (final h in ssh)
                      _HostRow(
                        host: HostRef.ssh(h.id),
                        title: h.name,
                        subtitle: 'SSH · ${h.address}',
                        active: active == HostRef.ssh(h.id),
                        onTap: () => pick(HostRef.ssh(h.id)),
                      ),
                    for (final h in relayHosts)
                      _HostRow(
                        host: HostRef.relay(h.id, name: h.name),
                        title: h.name,
                        subtitle: h.platform == null
                            ? l10n.remoteRemoteLabel
                            : l10n.remoteRemotePlatform(RelayHost.platformLabel(h.platform!)),
                        active: active == HostRef.relay(h.id),
                        relay: h,
                        onTap: () => pick(HostRef.relay(h.id, name: h.name)),
                      ),
                  ],
                ),
              if (relayHosts.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 8, 0, SheetTitleBar.inset + 8, 12),
                  child: Text(
                    l10n.remoteRelaySwitchWarning,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                  ),
                ),
              const AgentBackendSection(),
              SheetGroup(
                margin: margin,
                children: [
                  // The hive is a tap from the drawer: all the agents of all Hosts, and their rooms.
                  if (!isDesktop) const HiveEntryTile(),
                  SettingsTile(
                    icon: hasHosts ? AppIcons.configure : AppIcons.add,
                    tinted: false,
                    title: hasHosts ? l10n.remoteManageHosts : l10n.remoteConnectComputer,
                    subtitle: hasHosts ? null : l10n.remoteConnectionMethods,
                    onTap: () {
                      Navigator.of(context).pop();
                      onManage();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}

class _HostRow extends ConsumerWidget {
  const _HostRow({
    required this.host,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.onTap,
    this.relay,
  });

  final HostRef host;
  final String title;
  final String subtitle;
  final bool active;
  final VoidCallback onTap;
  final RelayHost? relay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // Only the active host needs a live link. Relay presence is already available.
    final HostStatusView? view = active
        ? watchHostStatus(ref, host)
        : relay != null
        ? HostStatusView.ofRelayHost(relay!)
        : null;
    return Semantics(
      key: ValueKey('host-row-${host.kind.name}-${host.id}'),
      selected: active,
      inMutuallyExclusiveGroup: true,
      child: SettingsTile(
        icon: hostKindIcon(host.kind),
        tinted: false,
        title: title,
        subtitle: subtitle,
        onTap: onTap,
        value: view == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedStatusDot(tone: view.tone, size: 7),
                  const SizedBox(width: 6),
                  Text(view.label),
                ],
              ),
        trailing: active ? Icon(AppIcons.selected, size: 20, color: scheme.primary) : const SizedBox(width: 20),
      ),
    );
  }
}
