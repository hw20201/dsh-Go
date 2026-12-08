// DeepSeek's recognizer (api-docs.deepseek.com/zh-cn/guides/asr):
// a recording (WAV, ≤120 s, ≤8 MiB) to text.
//
// Who pays decides the way there. The signed-in DeepSeek account's token never
// leaves the engine, so those requests go through the bridge
// (`/dsh-go/v1/speech`, runtime/bridge/dsh-go-bridge/lib/speech.js), which
// sends them with it. Without an account, the API key in 设置 goes straight to
// api.deepseek.com from the phone. Account first: it is what 默认免配置 means.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../state/account_state.dart';
import '../state/connection_state.dart';
import '../state/settings_state.dart';

/// The longest recording the recognizer takes, less a margin.
const deepSeekAsrMaxSeconds = 118;
const deepSeekAsrMaxBytes = 8 * 1024 * 1024;

const _api = 'https://api.deepseek.com';
const _bridge = '/dsh-go/v1/speech';

enum DeepSeekSpeechFailure {
  /// No account and no key: nothing to pay with.
  noCredential,

  /// Signed in, but the account cannot pay for speech here: the DSH connected
  /// to predates speech (its bridge has no speech route), or it is reached
  /// through DSH Remote.
  accountUnusable,

  /// The account was signed out or its sign-in expired.
  signIn,

  /// The API key was refused.
  unauthorized,
  insufficientBalance,
  rateLimited,

  /// Nothing readable, refused by moderation, or audio it can't read.
  rejected,
  tooLarge,
  busy,
  network,

  /// An answer that isn't what the API promises.
  protocol,

  /// A key would have gone over the network unencrypted (an http address).
  insecure,
}

class DeepSeekSpeechError implements Exception {
  const DeepSeekSpeechError(this.failure, [this.detail = '']);

  final DeepSeekSpeechFailure failure;

  /// The service's own words, for the settings page; never a credential.
  final String detail;

  @override
  String toString() => 'DeepSeekSpeechError(${failure.name}${detail.isEmpty ? '' : ': $detail'})';
}

/// How a request is paid for: the account through the engine, or a key.
enum DeepSeekSpeechRoute { account, apiKey, hostKey }

abstract class DeepSeekSpeech {
  DeepSeekSpeechRoute get route;

  /// What was said in [wav].
  Future<String> transcribe(Uint8List wav);

  /// Stops what is under way; the streams end with nothing more.
  void close();
}

DeepSeekSpeechFailure _failureOf(int status, {required bool account}) => switch (status) {
  401 => account ? DeepSeekSpeechFailure.signIn : DeepSeekSpeechFailure.unauthorized,
  402 => DeepSeekSpeechFailure.insufficientBalance,
  400 || 415 => DeepSeekSpeechFailure.rejected,
  413 => DeepSeekSpeechFailure.tooLarge,
  429 => DeepSeekSpeechFailure.rateLimited,
  502 => DeepSeekSpeechFailure.network,
  >= 500 => DeepSeekSpeechFailure.busy,
  _ => DeepSeekSpeechFailure.protocol,
};

/// The bridge's own code first (`speech/no-credential` is a 401 too), then the status.
DeepSeekSpeechFailure _bridgeFailure(int status, List<int> body, {required bool account}) {
  try {
    final json = jsonDecode(utf8.decode(body, allowMalformed: true));
    final code = json is Map && json['error'] is Map ? (json['error'] as Map)['code'] : null;
    switch (code) {
      case 'speech/no-credential':
        return DeepSeekSpeechFailure.noCredential;
      case 'speech/sign-in-required':
        return DeepSeekSpeechFailure.signIn;
      case 'speech/unauthorized':
        return DeepSeekSpeechFailure.unauthorized;
      case 'speech/upstream-unreachable':
        return DeepSeekSpeechFailure.network;
    }
  } on FormatException {
    // Not the bridge's JSON (an older engine's 404 page): by status.
  }
  return _failureOf(status, account: account);
}

/// The message in an error body (`{"error":{"message"}}` or plain text), short.
String _detail(List<int> body) {
  final text = utf8.decode(body.take(400).toList(), allowMalformed: true).trim();
  try {
    final json = jsonDecode(text);
    if (json is Map && json['error'] is Map) {
      final error = json['error'] as Map;
      if (error['code'] == 'speech/no-credential') return 'no-credential';
      if (error['message'] is String) return error['message'] as String;
    }
  } on FormatException {
    // Plain text.
  }
  return text.replaceAll('\n', ' ');
}

String _textOf(List<int> body) {
  Object? json;
  try {
    json = jsonDecode(utf8.decode(body));
  } on FormatException {
    throw const DeepSeekSpeechError(DeepSeekSpeechFailure.protocol, 'not JSON');
  }
  if (json is Map && json['text'] is String) return (json['text'] as String).trim();
  throw const DeepSeekSpeechError(DeepSeekSpeechFailure.protocol, 'no text');
}

class DirectDeepSeekSpeech implements DeepSeekSpeech {
  DirectDeepSeekSpeech(this._key, {http.Client Function()? client, this.base = _api})
    : _client = (client ?? http.Client.new)();

  final String _key;
  final http.Client _client;
  final String base;
  @override
  DeepSeekSpeechRoute get route => DeepSeekSpeechRoute.apiKey;

  @override
  Future<String> transcribe(Uint8List wav) async {
    if (wav.length > deepSeekAsrMaxBytes) throw const DeepSeekSpeechError(DeepSeekSpeechFailure.tooLarge);
    final request = http.MultipartRequest('POST', Uri.parse('$base/v1/tools/asr'))
      ..headers['authorization'] = 'Bearer $_key'
      ..files.add(http.MultipartFile.fromBytes('file', wav, filename: 'speech.wav'));
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 60)))
          .timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw const DeepSeekSpeechError(DeepSeekSpeechFailure.busy, 'timeout');
    } on Object catch (error) {
      throw DeepSeekSpeechError(DeepSeekSpeechFailure.network, error.toString().split('\n').first);
    }
    if (response.statusCode != 200) {
      throw DeepSeekSpeechError(_failureOf(response.statusCode, account: false), _detail(response.bodyBytes));
    }
    return _textOf(response.bodyBytes);
  }

  @override
  void close() => _client.close();
}

/// Through the engine's bridge, which pays with the signed-in account or the
/// host's own key.
class BridgeDeepSeekSpeech implements DeepSeekSpeech {
  BridgeDeepSeekSpeech(this._connection, this.route);

  final DshConnection _connection;
  @override
  final DeepSeekSpeechRoute route;
  bool get _account => route == DeepSeekSpeechRoute.account;

  @override
  Future<String> transcribe(Uint8List wav) async {
    if (wav.length > deepSeekAsrMaxBytes) throw const DeepSeekSpeechError(DeepSeekSpeechFailure.tooLarge);
    final DshHttpResponse response;
    try {
      response = await _connection.postBytes(
        '$_bridge/asr',
        wav,
        contentType: 'audio/wav',
        timeout: const Duration(seconds: 90),
        maxResponseBytes: 256 * 1024,
      );
    } on DshTransportException catch (error) {
      throw DeepSeekSpeechError(DeepSeekSpeechFailure.network, error.message);
    }
    if (response.statusCode != 200) {
      throw DeepSeekSpeechError(
        _bridgeFailure(response.statusCode, response.body, account: _account),
        _detail(response.body),
      );
    }
    return _textOf(response.body);
  }

  @override
  void close() {}
}

/// What the bridge says it can pay with, read once per engine connection
/// (a sign-in or sign-out reads it again: [invalidateDeepSeekSpeech]).
class _BridgeProbe {
  _BridgeProbe(this.client, this.route, this.at);
  final DshClient client;
  final DeepSeekSpeechRoute? route;
  final DateTime at;
}

_BridgeProbe? _probe;

/// Forget what the bridge said (after signing in or out).
void invalidateDeepSeekSpeech() => _probe = null;

Future<DeepSeekSpeechRoute?> _bridgeRoute(DshClient client) async {
  final cached = _probe;
  if (cached != null &&
      identical(cached.client, client) &&
      DateTime.now().difference(cached.at) < const Duration(minutes: 2)) {
    return cached.route;
  }
  final carrier = client.carrier;
  DeepSeekSpeechRoute? route;
  if (carrier is DshHttpCarrier) {
    try {
      final response = await carrier.connection.getBounded(
        _bridge,
        maxBytes: 4096,
        timeout: const Duration(seconds: 4),
      );
      if (response.statusCode == 200) {
        final json = jsonDecode(utf8.decode(response.body));
        route = switch (json is Map ? json['credential'] : null) {
          'account' => DeepSeekSpeechRoute.account,
          'api-key' => DeepSeekSpeechRoute.hostKey,
          _ => null,
        };
      }
    } on Object {
      // An engine without the speech routes (older bridge), or not reachable now.
    }
  }
  _probe = _BridgeProbe(client, route, DateTime.now());
  return route;
}

/// Who pays for speech now, or null when nobody can: the signed-in account
/// (through the engine), else the API key in 设置, else the host's own key.
typedef DeepSeekSpeechResolver = Future<DeepSeekSpeech?> Function();

/// The account was turned away by the speech endpoints (signed out, or they
/// take only a platform API key): from then on, while the app runs, speech
/// goes straight to the API key in 设置.
bool _accountRefused = false;

@visibleForTesting
void resetDeepSeekAccountRefusal() => _accountRefused = false;

/// The signed-in account first; if it is turned away (401), use the API key
/// in 设置 for this recording and every later one.
class AccountThenKeySpeech implements DeepSeekSpeech {
  AccountThenKeySpeech(this._account, this._key);

  final DeepSeekSpeech _account;
  final DeepSeekSpeech Function() _key;
  DeepSeekSpeech? _fallback;
  bool _closed = false;

  @override
  DeepSeekSpeechRoute get route => (_fallback ?? _account).route;

  static bool _refused(DeepSeekSpeechError error) => error.failure == DeepSeekSpeechFailure.signIn;

  /// The key from now on. The account is left open: other requests already on
  /// it finish (or are refused and come here too).
  DeepSeekSpeech? _toKey() {
    _accountRefused = true;
    if (_closed) return null;
    return _fallback ??= _key();
  }

  @override
  Future<String> transcribe(Uint8List wav) async {
    if (_fallback case final key?) return key.transcribe(wav);
    try {
      return await _account.transcribe(wav);
    } on DeepSeekSpeechError catch (error) {
      final key = _refused(error) ? _toKey() : null;
      if (key == null) rethrow;
      return key.transcribe(wav);
    }
  }

  @override
  void close() {
    _closed = true;
    _account.close();
    _fallback?.close();
  }
}

final deepSeekSpeechHttpProvider = Provider<http.Client Function()>((ref) => http.Client.new);

final deepSeekSpeechProvider = Provider<DeepSeekSpeechResolver>((ref) {
  return () async {
    final client = ref.read(activeConnectionProvider).value?.client;
    final bridge = client == null ? null : await _bridgeRoute(client);
    final carrier = client?.carrier;
    final key = ref.read(settingsProvider).apiKey.trim();
    DeepSeekSpeech direct() => DirectDeepSeekSpeech(key, client: ref.read(deepSeekSpeechHttpProvider));
    if (bridge == DeepSeekSpeechRoute.account && carrier is DshHttpCarrier && !(_accountRefused && key.isNotEmpty)) {
      final account = BridgeDeepSeekSpeech(carrier.connection, bridge!);
      return key.isEmpty ? account : AccountThenKeySpeech(account, direct);
    }
    if (key.isNotEmpty) return direct();
    if (bridge == DeepSeekSpeechRoute.hostKey && carrier is DshHttpCarrier) {
      return BridgeDeepSeekSpeech(carrier.connection, bridge!);
    }
    return null;
  };
});

/// Why [deepSeekSpeechProvider] has nothing to offer: signed in, the account
/// cannot pay for speech here; else there is no account and no key.
final deepSeekSpeechGapProvider = Provider<DeepSeekSpeechFailure Function()>(
  (ref) =>
      () => ref.read(accountProvider).signedIn
      ? DeepSeekSpeechFailure.accountUnusable
      : DeepSeekSpeechFailure.noCredential,
);
