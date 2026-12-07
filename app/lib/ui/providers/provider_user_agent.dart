import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/providers_state.dart';
import '../common/app_dialog.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';

/// Reads from the active Host, independently of the saved request headers.
class ProviderUserAgentStatus extends ConsumerWidget {
  const ProviderUserAgentStatus({super.key, this.providerId, this.asRow = false});

  final String? providerId;
  final bool asRow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final query = providerUserAgentProvider(providerId);
    final state = ref.watch(query);
    final info = state.value;
    final connected = ref.watch(providerBackendProvider) != null;
    final message = !connected
        ? l10n.engineProviderWaitingEngine
        : state.isLoading
        ? l10n.engineProviderUserAgentChecking
        : state.hasError
        ? l10n.engineProviderUserAgentReadFailed
        : info == null
        ? l10n.engineProviderUserAgentUnsupported
        : asRow
        ? '${info.effectiveUserAgent.isEmpty ? l10n.engineProviderUserAgentEmpty : info.effectiveUserAgent}\n${info.configuredUserAgent == null ? l10n.engineProviderUserAgentDefault : l10n.engineProviderUserAgentCustom}'
        : l10n.engineProviderUserAgentSupported;
    void retry() => ref.invalidate(query);
    if (asRow) {
      return ListPageRow(
        icon: AppIcons.link,
        title: 'User-Agent',
        subtitle: message,
        subtitleMaxLines: 6,
        chevron: false,
        onTap: connected && !state.isLoading && (state.hasError || info == null) ? retry : null,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message, style: Theme.of(context).textTheme.bodySmall),
        if (connected && !state.isLoading && (state.hasError || info == null))
          TextButton(onPressed: retry, child: Text(l10n.commonRetry)),
      ],
    );
  }
}

/// A saved settings value alone does not establish what the Host will send.
Future<void> confirmProviderUserAgent(
  BuildContext context,
  ProviderBackend backend,
  String route, {
  String? expected,
  bool Function()? isCurrent,
}) async {
  final l10n = context.l10n;
  String message;
  try {
    final info = await backend.userAgent(provider: route);
    if (info == null) {
      message = l10n.engineProviderUserAgentUnsupported;
    } else {
      final value = info.effectiveUserAgent.isEmpty ? l10n.engineProviderUserAgentEmpty : info.effectiveUserAgent;
      message = l10n.engineProviderUserAgentEffective(value);
      if (expected == null ? info.configuredUserAgent != null : info.effectiveUserAgent != expected.trim()) {
        message = '$message\n\n${l10n.engineProviderUserAgentMismatch}';
      }
    }
  } catch (_) {
    message = l10n.engineProviderUserAgentSavedReadFailed;
  }
  if (!context.mounted || isCurrent?.call() == false) return;
  await showAppDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.commonSaved),
      content: SelectableText(message),
      actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text(l10n.commonDone))],
    ),
  );
}
