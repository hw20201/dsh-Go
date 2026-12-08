// Bot/group presets are persistent DS Bot settings. The host propagates them
// to each actual Session and future parts; no DSH session ID is guessed here.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/bots_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../features/feature_format.dart' show permissionName, permissionHint;
import '../features/permission_page.dart' show confirmPermission;
import '../theme/app_icons.dart';
import 'bot_action_scope.dart';

Future<void> showBotPermissionSheet(BuildContext context, WidgetRef ref, {String? botId, String? roomId}) {
  final scope = BotActionScope(ref, botId: botId, roomId: roomId);
  if (!scope.current(context, ref)) return Future.value();
  return showAppSheet<void>(context, isScrollControlled: true, builder: (_) => BotPermissionSheet(scope: scope));
}

class BotPermissionSheet extends ConsumerStatefulWidget {
  const BotPermissionSheet({super.key, required this.scope});
  final BotActionScope scope;
  @override
  ConsumerState<BotPermissionSheet> createState() => _BotPermissionSheetState();
}

class _BotPermissionSheetState extends ConsumerState<BotPermissionSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _pick(String? permission) async {
    final scope = widget.scope;
    if (_busy || !scope.current(context, ref)) return;
    final options = ref.read(dsBotProvider).team?.permissions?.options;
    if (permission != null && options?.any((o) => o.value == permission) != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (permission != null && !await confirmPermission(context, permission)) return;
      if (!mounted || !scope.current(context, ref)) return;
      if (scope.roomId != null) {
        await scope.api!.setRoomPermission(scope.roomId!, permission);
      } else {
        await scope.api!.setBotPermission(scope.botId!, permission!);
      }
      if (!mounted || !scope.current(context, ref)) return;
      final team = await ref.read(dsBotProvider.notifier).refreshForAction(scope.api!);
      if (!mounted || !scope.current(context, ref)) return;
      final bot = team.bot(scope.botId);
      final room = team.room(scope.roomId);
      final confirmed = scope.roomId != null
          ? room != null && room.permission == permission
          : bot != null && bot.permission == permission;
      if (!confirmed) {
        setState(() => _error = context.l10n.featuresSwitchFailed);
        return;
      }
      if (mounted && scope.current(context, ref)) Navigator.pop(context);
    } catch (error) {
      if (mounted && scope.current(context, ref)) setState(() => _error = describeDsBotError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final status = ref.watch(dsBotProvider);
    final scope = widget.scope;
    final team = status.team;
    final room = team?.room(scope.roomId);
    final bot = team?.bot(scope.botId);
    final selected = room?.permission ?? bot?.permission;
    final catalog = team?.permissions;
    final enabled = !_busy && status.ready && scope.current(context, ref);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.featuresPermissions),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(
                '${room?.name ?? bot?.name ?? ''}\n${room != null ? l10n.botsRoomPermissionHint : l10n.botsBotPermissionHint}',
              ),
            ),
            if (!scope.connected(context, ref))
              Padding(padding: const EdgeInsets.all(20), child: Text(l10n.botsFolderUnavailable))
            else if (catalog == null || catalog.options.isEmpty)
              Padding(padding: const EdgeInsets.all(20), child: Text(l10n.featuresPermissionsReadFailed))
            else ...[
              if (room != null)
                ListTile(
                  key: const ValueKey('bot-permission-inherit'),
                  title: Text(l10n.botsPermissionInherit),
                  trailing: selected == null ? const Icon(AppIcons.selected) : null,
                  enabled: enabled,
                  onTap: enabled ? () => _pick(null) : null,
                ),
              for (final option in catalog.options)
                ListTile(
                  key: ValueKey('bot-permission-${option.value}'),
                  title: Text(permissionName(option.value, option.name)),
                  subtitle: Text(permissionHint(option.value, option.description) ?? option.description),
                  trailing: (selected ?? (room == null ? catalog.defaultPreset : null)) == option.value
                      ? const Icon(AppIcons.selected)
                      : null,
                  enabled: enabled,
                  onTap: enabled ? () => _pick(option.value) : null,
                ),
            ],
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) Padding(padding: const EdgeInsets.all(20), child: Text(_error!)),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
