import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'plugin_panel_resolver.dart';

/// Unified entry point for opening any plugin's web settings panel.
///
/// Direct / HTTP-backed connections open [PluginWebPanelPage] with scoped
/// session-cookie sync. Relay connections (no direct HTTP baseUri) get a
/// graceful fallback notice pointing at DSH Web.
Future<void> openPluginWebPanel(
  BuildContext context,
  WidgetRef ref,
  PluginWebPanelTarget target,
) async {
  final l10n = context.l10n;
  final conn = ref.read(activeConnectionProvider).value;

  if (conn == null) return _panelNotice(context, l10n.pluginPanelNotConnected);
  if (!target.isAvailable) return _panelNotice(context, l10n.pluginPanelRequiresRunning);
  final baseUri = conn.kind == HostKind.relay ? null : conn.client.directBaseUri;
  if (baseUri == null) return _panelNotice(context, l10n.pluginPanelUseWebForRelay);
  final targetUri = target.resolveUri(baseUri);
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => PluginWebPanelPage(
        title: target.title,
        targetUri: targetUri,
        client: conn.client,
      ),
    ),
  );
}

Future<void> _panelNotice(BuildContext context, String message) async {
  // A modal sheet can sit above the page's Scaffold or have none at all.
  if (Scaffold.maybeOf(context) == null) {
    await showAppDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text(dialog.l10n.commonClose))],
      ),
    );
    return;
  }
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Full-screen WebView host for a plugin's web settings panel over a direct
/// HTTP host connection, reusing the app's persisted signed cookie.
class PluginWebPanelPage extends ConsumerStatefulWidget {
  const PluginWebPanelPage({
    super.key,
    required this.title,
    required this.targetUri,
    required this.client,
  });

  final String title;
  final Uri targetUri;
  final DshClient client;

  @override
  ConsumerState<PluginWebPanelPage> createState() => _PluginWebPanelPageState();
}

class _PluginWebPanelPageState extends ConsumerState<PluginWebPanelPage> {
  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();

  int _progress = 0;
  bool _syncingCookies = true;
  String? _errorMessage;
  int? _httpErrorStatus;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(_buildNavigationDelegate());
    unawaited(_syncCookieAndLoad());
  }

  NavigationDelegate _buildNavigationDelegate() {
    final allowedScheme = widget.targetUri.scheme;
    final allowedHost = widget.targetUri.host;
    final allowedPort = widget.targetUri.port;
    return NavigationDelegate(
      onProgress: (progress) {
        if (!mounted) return;
        setState(() => _progress = progress);
      },
      onPageStarted: (_) {
        if (!mounted) return;
        setState(() {
          _errorMessage = null;
          _httpErrorStatus = null;
        });
      },
      onWebResourceError: (error) {
        if (error.isForMainFrame != true || !mounted) return;
        setState(() => _errorMessage = error.description);
      },
      onHttpError: (error) {
        final status = error.response?.statusCode;
        final reqUri = error.request?.uri;
        if (status == null || status < 400 || !mounted) return;
        if (reqUri != null &&
            reqUri.host == allowedHost &&
            reqUri.path == widget.targetUri.path) {
          setState(() => _httpErrorStatus = status);
        }
      },
      onNavigationRequest: (request) {
        final uri = Uri.tryParse(request.url);
        if (uri == null) return NavigationDecision.prevent;
        final isSameOrigin = uri.scheme == allowedScheme &&
            uri.host == allowedHost &&
            uri.port == allowedPort;
        return isSameOrigin
            ? NavigationDecision.navigate
            : NavigationDecision.prevent;
      },
    );
  }

  /// Syncs the active host's signed [DshCookie] into the platform WebView
  /// cookie store without clearing unrelated cookies or localStorage.
  Future<void> _syncCookieAndLoad() async {
    if (mounted) {
      setState(() {
        _syncingCookies = true;
        _errorMessage = null;
        _httpErrorStatus = null;
      });
    }
    try {
      final cookie = widget.client.sessionCookie;
      if (cookie != null && cookie.name.isNotEmpty) {
        await _cookieManager.setCookie(
          WebViewCookie(
            name: cookie.name,
            value: cookie.value,
            domain: widget.targetUri.host,
            path: '/',
          ),
        );
      }
      if (!mounted) return;
      setState(() => _syncingCookies = false);
      await _controller.loadRequest(widget.targetUri);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncingCookies = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _handleBack() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final theme = Theme.of(context);
    final hasError = _errorMessage != null || _httpErrorStatus != null;
    final showProgress = _syncingCookies || (_progress > 0 && _progress < 100);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            IconButton(
              tooltip: l10n.commonRetry,
              icon: const Icon(AppIcons.refresh),
              onPressed:
                  _syncingCookies ? null : () => unawaited(_syncCookieAndLoad()),
            ),
          ],
          bottom: showProgress
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    value: _syncingCookies ? null : _progress / 100,
                    minHeight: 2,
                  ),
                )
              : null,
        ),
        body: hasError
            ? _PanelErrorView(
                colors: colors,
                theme: theme,
                title: _httpErrorStatus == 401 || _httpErrorStatus == 403
                    ? l10n.pluginPanelAuthExpired
                    : l10n.pluginPanelLoadFailed,
                detail: _httpErrorStatus != null
                    ? 'HTTP $_httpErrorStatus'
                    : (_errorMessage ?? ''),
                retryLabel: l10n.commonRetry,
                onRetry: () => unawaited(_syncCookieAndLoad()),
              )
            : WebViewWidget(controller: _controller),
      ),
    );
  }
}

class _PanelErrorView extends StatelessWidget {
  const _PanelErrorView({
    required this.colors,
    required this.theme,
    required this.title,
    required this.detail,
    required this.retryLabel,
    required this.onRetry,
  });

  final DshColors colors;
  final ThemeData theme;
  final String title;
  final String detail;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                detail,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: colors.textTertiary),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(onPressed: onRetry, child: Text(retryLabel)),
          ],
        ),
      ),
    );
  }
}
