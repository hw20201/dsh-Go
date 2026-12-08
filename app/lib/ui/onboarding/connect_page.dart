import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/account_state.dart';
import '../../state/onboarding_state.dart';
import '../account/account_widgets.dart';
import '../providers/provider_form_page.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'api_key_page.dart';
import 'onboarding_scaffold.dart';

/// First-run "connect DeepSeek" step: DeepSeek account sign-in first (no API
/// key needed), the API key as the alternative, another provider (own Base URL
/// and key), or skip for now.
class ConnectPage extends ConsumerStatefulWidget {
  const ConnectPage({super.key, required this.onDone});

  /// Called after a successful sign-in, a saved key, a saved custom provider,
  /// or "稍后设置".
  final VoidCallback onDone;

  @override
  ConsumerState<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends ConsumerState<ConnectPage> {
  late final AppLifecycleListener _lifecycle;
  bool _keyEntry = false;
  bool _succeeded = false;

  /// Depth of the page shown last (choice 0, key entry / signing in 1): going
  /// deeper slides forward, coming back slides back.
  int _depth = 0;
  bool _forward = true;
  Timer? _doneTimer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _doneTimer?.cancel();
    super.dispose();
  }

  Future<void> _signIn() => ref.read(accountProvider.notifier).signIn(brightness: Theme.of(context).brightness);

  void _onResume() {
    ref.read(accountProvider.notifier).noteAppResumed();
  }

  void _onSignedIn() {
    if (_succeeded) return;
    setState(() => _succeeded = true);
    // Signed in counts as "connected": don't bring this step back on the next launch.
    unawaited(ref.read(onboardingPrefsProvider.notifier).setKeySkipped(true));
    _doneTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) widget.onDone();
    });
  }

  Future<void> _skip() async {
    await ref.read(onboardingPrefsProvider.notifier).setKeySkipped(true);
    widget.onDone();
  }

  /// The add-provider form over this step; the engine is already starting.
  Future<void> _otherProvider() async {
    ref.read(accountProvider.notifier).dismissFailure();
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ProviderFormPage()));
    if (id == null || !mounted) return;
    await ref.read(onboardingPrefsProvider.notifier).setKeySkipped(true);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accountProvider.select((s) => s.signedIn), (prev, signedIn) {
      if (signedIn && prev == false) _onSignedIn();
    });
    final state = ref.watch(accountProvider);
    final Widget page;
    if (_keyEntry) {
      page = ApiKeyPage(
        key: const ValueKey('key'),
        onDone: widget.onDone,
        onBack: () => setState(() => _keyEntry = false),
      );
    } else if (_succeeded || state.signingIn) {
      page = _SigningIn(key: const ValueKey('signing'), state: state, succeeded: _succeeded);
    } else {
      page = _Choose(
        key: const ValueKey('choose'),
        state: state,
        onSignIn: _signIn,
        onApiKey: () {
          ref.read(accountProvider.notifier).dismissFailure();
          setState(() => _keyEntry = true);
        },
        onOther: _otherProvider,
        onSkip: _skip,
      );
    }
    final depth = page is _Choose ? 0 : 1;
    if (depth != _depth) {
      _forward = depth > _depth;
      _depth = depth;
    }
    return PopScope<void>(
      canPop: page is _Choose,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || _succeeded) return;
        if (_keyEntry) {
          setState(() => _keyEntry = false);
        } else if (state.signingIn) {
          unawaited(ref.read(accountProvider.notifier).cancel());
        }
      },
      child: OnboardingSwitcher(forward: _forward, child: page),
    );
  }
}

class _Choose extends StatelessWidget {
  const _Choose({
    super.key,
    required this.state,
    required this.onSignIn,
    required this.onApiKey,
    required this.onOther,
    required this.onSkip,
  });

  final AccountState state;
  final VoidCallback onSignIn;
  final VoidCallback onApiKey;
  final VoidCallback onOther;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final unsupported = state.phase == AccountPhase.unsupported;
    return OnboardingScaffold(
      children: [
        const Spacer(),
        OnboardingHeader(
          icon: AppIcons.account,
          title: l10n.shellConnectDeepSeek,
          message: l10n.shellConnectDeepSeekMessage,
        ),
        const SizedBox(height: 28),
        const AccountFacts(),
        if (state.failure case final failure?) ...[const SizedBox(height: 16), SignInFailureCard(failure: failure)],
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        if (unsupported)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              l10n.shellAccountSignInUnsupported,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.warning),
            ),
          )
        else ...[
          FilledButton(onPressed: onSignIn, child: Text(l10n.shellSignInDeepSeek)),
          const SizedBox(height: 10),
        ],
        OutlinedButton(onPressed: onApiKey, child: Text(l10n.shellUseApiKey)),
        const SizedBox(height: 6),
        // Two equal halves: the quieter ways on.
        Row(
          children: [
            for (final (label, onTap) in [(l10n.shellOtherProviders, onOther), (l10n.shellSetUpLater, onSkip)])
              Expanded(
                child: TextButton(
                  onPressed: onTap,
                  style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                  child: Text(label),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _SigningIn extends StatelessWidget {
  const _SigningIn({super.key, required this.state, required this.succeeded});

  final AccountState state;
  final bool succeeded;

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      children: [
        const Spacer(flex: 3),
        SignInStatus(state: state, succeeded: succeeded, haloSize: 148),
        const Spacer(flex: 3),
        const SizedBox(height: 24),
        // Keep the slot when done so the halo does not jump.
        Opacity(
          opacity: succeeded ? 0 : 1,
          child: IgnorePointer(
            ignoring: succeeded,
            child: SignInActions(state: state),
          ),
        ),
      ],
    );
  }
}
