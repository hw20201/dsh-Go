import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../update/android_shell_channel.dart';
import '../shell/page_frame.dart';

/// Wireless debugging pairing used only by the update installer.
class UpdateAdbPairingPage extends StatefulWidget {
  const UpdateAdbPairingPage({super.key});

  @override
  State<UpdateAdbPairingPage> createState() => _UpdateAdbPairingPageState();
}

class _UpdateAdbPairingPageState extends State<UpdateAdbPairingPage> {
  final _channel = const AndroidShellChannel();
  final _code = TextEditingController();
  final _pairPort = TextEditingController();
  final _connectPort = TextEditingController();
  AndroidShellStatus _status = const AndroidShellStatus();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _code.clear();
    _code.dispose();
    _pairPort.dispose();
    _connectPort.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final status = await _channel.status();
    if (mounted) setState(() => _status = status);
  }

  int? _port(TextEditingController field) => field.text.isEmpty ? null : int.tryParse(field.text);
  bool _validPort(TextEditingController field) =>
      field.text.isEmpty || (_port(field) != null && _port(field)! >= 1 && _port(field)! <= 65535);

  Future<void> _run(Future<AndroidShellResult> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await action();
      if (!mounted) return;
      _error = result.ok ? null : result.errorCode;
      await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final valid = RegExp(r'^[0-9]{6}$').hasMatch(_code.text) && _validPort(_pairPort);
    Widget portField(TextEditingController controller, String label, String hint) => TextField(
      controller: controller,
      enabled: !_busy,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        helperMaxLines: 4,
        errorText: _validPort(controller) ? null : l10n.androidShellErrorInvalidArguments,
      ),
    );
    return AppPage.list(
      title: l10n.selfUpdatePairing,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.androidShellPairingGuide),
              TextButton(
                onPressed: _busy ? null : () => _run(_channel.startPairing),
                child: Text(l10n.androidShellStartPairing),
              ),
              Text(_status.adb.paired ? l10n.selfUpdateAdbPaired : l10n.selfUpdateAdbNotPaired),
              TextField(
                controller: _code,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: l10n.androidShellPairCode),
              ),
              portField(_pairPort, l10n.androidShellPairPort, l10n.androidShellPairPortHint),
              FilledButton(
                onPressed: _busy || !valid
                    ? null
                    : () => _run(() async {
                        final configured = await _channel.configure(enabled: true, backend: AndroidShellBackend.adb);
                        if (!configured.ok) return configured;
                        try {
                          return await _channel.pair(_code.text, port: _port(_pairPort));
                        } finally {
                          _code.clear();
                        }
                      }),
                child: Text(l10n.androidShellPairSubmit),
              ),
              portField(_connectPort, l10n.androidShellConnectPort, l10n.androidShellConnectPortHint),
              OutlinedButton(
                onPressed: _busy || !_status.adb.paired || !_validPort(_connectPort)
                    ? null
                    : () => _run(() => _channel.connect(port: _port(_connectPort))),
                child: Text(l10n.androidShellConnect),
              ),
              if (_error case final code?) Text(l10n.androidShellErrorCode(code)),
            ],
          ),
        ),
      ],
    );
  }
}
