import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/direct/direct_link.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/streaming_asr_model_state.dart';
import 'package:dsh_app/state/voice_settings.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/voice/streaming_asr_download.dart';
import 'package:dsh_app/voice/streaming_asr_model.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugins/support/fake_plugin_host.dart' show FakeMuxLink;
import 'support/composer_fakes.dart';
import 'support/harness.dart';

const _host = HostRef.direct('mac');
const _config = DirectHostConfig(id: 'mac', name: 'Workstation', baseUri: 'https://host.invalid');

class _SelectedHost extends ActiveHostController {
  @override
  HostRef build() => _host;
}

class _Wire extends FakeRpcCarrier {
  _Wire() : super({'speech/catalog': (_) => readySpeechCatalog()});
  bool closed = false;
  bool rejectMux = false;

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    if (rejectMux) throw const DshHttpException(401, 'session expired');
    return FakeMuxLink();
  }

  @override
  Future<void> close() async => closed = true;
}

class _Direct {
  final wires = <DshClient, _Wire>{};

  Future<DshClient> connect({
    required Uri baseUri,
    String? token,
    DshCookie? cookie,
    DshBasicAuth? basicAuth,
  }) async {
    final wire = _Wire();
    final client = DshClient.withCarrier(wire);
    wires[client] = wire;
    await client.mux.start();
    return client;
  }
}

class _Bridge extends FakeVoiceBridge {
  Completer<void>? starting;
  Completer<void>? cancelEntered;
  Completer<void>? cancelReply;

  @override
  Future<void> startRecognizer({String? language}) async {
    await super.startRecognizer(language: language);
    await starting?.future;
  }

  @override
  Future<void> cancel() async {
    await super.cancel();
    cancelEntered?.complete();
    await cancelReply?.future;
  }
}

class _LiveModels extends StreamingAsrModelStore {
  _LiveModels(this.reply) : super(Directory.systemTemp);
  final Completer<StreamingAsrModel?> reply;

  @override
  Future<StreamingAsrModel?> installed() => reply.future;
}

class _Scene {
  _Scene(this.backend, this.link, this.bridge, this.container, this.published);
  final _Direct backend;
  final DirectHostLink link;
  final _Bridge bridge;
  final ProviderContainer container;
  final List<DshClient> published;

  DshClient get client => container.read(activeConnectionProvider).requireValue!.client;
  Composer composer(WidgetTester tester) => tester.widget<Composer>(find.byType(Composer));
  VoiceInputController voice(WidgetTester tester) => composer(tester).voice!;

  static Future<_Scene> mount(
    WidgetTester tester, {
    VoiceMode mode = VoiceMode.system,
    String? session = 'first-chat',
    StreamingAsrModelStore? liveModels,
  }) async {
    SharedPreferences.setMockInitialValues({
      VoiceSettingsController.preferenceKey: mode.name,
      HostsController.directPrefsKey: jsonEncode([_config.toJson()]),
    });
    usePhoneView(tester);
    mockClipboard(tester);
    final backend = _Direct();
    final link = DirectHostLink(
      config: _config,
      loadSecrets: () async => const DirectSecrets(token: 'fixture-token'),
      connectClient: backend.connect,
    );
    final bridge = _Bridge();
    final published = <DshClient>[];
    final subscription = link.clients.listen(published.add);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
      await subscription.cancel();
      await link.close();
    });
    final harness = ChatHarness(session: session);
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [
          for (final override in harness.overrides)
            if (override.origin != activeConnectionProvider) override,
          activeHostProvider.overrideWith(_SelectedHost.new),
          hostLinkProvider.overrideWith((ref, host) => link),
          hostNameProvider.overrideWith((ref, host) => 'Workstation'),
          voiceBridgeProvider.overrideWithValue(bridge),
          if (liveModels != null) streamingAsrModelStoreProvider.overrideWith((ref) async => liveModels),
        ],
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    await container.read(hostsProvider.notifier).ready;
    await container.read(remoteConnectionProvider(_host).future);
    await pumpFrames(tester);
    final scene = _Scene(backend, link, bridge, container, published);
    expect(scene.client, same(link.currentClient));
    await scene.voice(tester).refresh();
    return scene;
  }

  Future<void> start(WidgetTester tester) async {
    await tester.tap(find.byIcon(AppIcons.voice));
    await tester.pump();
    await tester.pump();
    expect(voice(tester).phase, VoicePhase.listening);
  }

  Future<void> reconnect(WidgetTester tester) async {
    final before = client;
    final screen = tester.state(find.byType(ChatScreen));
    final controller = voice(tester);
    final nextClient = link.clients.first;
    backend.wires[before]!.rejectMux = true;
    before.mux.reconnect();
    await tester.pump();
    expect(before.mux.state, DshConnectionState.unauthorized);
    expect(link.status.phase, HostLinkPhase.reconnecting);
    container.read(remoteConnectionProvider(_host).notifier).retry();
    await tester.pump();
    await nextClient;
    await tester.pump();
    final replacement = container.read(remoteConnectionProvider(_host)).requireValue;
    expect(replacement!.client, isNot(same(before)));
    expect(client, same(replacement.client));
    expect(published, contains(same(replacement.client)));
    expect(backend.wires[before]!.closed, isTrue);
    expect(container.read(activeHostProvider), _host);
    expect(container.read(currentSessionProvider), 'first-chat');
    expect(tester.state(find.byType(ChatScreen)), same(screen));
    expect(voice(tester), same(controller));
  }
}

void main() {
  setUpAll(loadTestFonts);

  for (final mode in [VoiceMode.system, VoiceMode.auto]) {
    testWidgets('${mode.name} phone dictation keeps its draft through a real same-host client replacement', (
      tester,
    ) async {
      final scene = await _Scene.mount(tester, mode: mode);
      await scene.start(tester);
      expect(scene.voice(tester).engine, VoiceEngine.system);
      scene.bridge.emit(const VoicePartial('spoken words'));
      await tester.pump();
      expect(scene.composer(tester).controller.text, 'spoken words');
      await scene.reconnect(tester);
      expect(scene.voice(tester).phase, VoicePhase.listening);
      expect(scene.bridge.calls, isNot(contains('cancel')));
      expect(scene.composer(tester).controller.text, 'spoken words');
      scene.bridge.emit(const VoiceFinal('completed words'));
      await tester.pump();
      expect(scene.voice(tester).phase, VoicePhase.idle);
      expect(scene.composer(tester).controller.text, 'completed words');
      expect(scene.container.read(draftStoreProvider).drafts['first-chat']?.text, 'completed words');
      expect(scene.bridge.calls.where((call) => call == 'recognizer'), hasLength(1));
      expect(
        scene.backend.wires.values.expand((wire) => wire.calls).where((call) => call.$1.startsWith('speech/')),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a stopped system recognizer can finish after the same-host reconnect', (tester) async {
    final scene = await _Scene.mount(tester);
    await scene.start(tester);
    scene.bridge.emit(const VoicePartial('partial'));
    await tester.pump();
    await scene.voice(tester).stop();
    expect(scene.voice(tester).phase, VoicePhase.transcribing);
    await scene.reconnect(tester);
    expect(scene.voice(tester).phase, VoicePhase.transcribing);
    scene.bridge.emit(const VoiceFinal('final'));
    await tester.pump();
    expect(scene.composer(tester).controller.text, 'final');
    expect(scene.bridge.calls.where((call) => call == 'stop'), hasLength(1));
    expect(scene.bridge.calls, isNot(contains('cancel')));
  });

  testWidgets('a pending system start acknowledgement survives the same-host reconnect', (tester) async {
    final scene = await _Scene.mount(tester);
    final gate = scene.bridge.starting = Completer<void>();
    final starting = scene.voice(tester).start();
    await tester.pump();
    expect(scene.voice(tester).engine, VoiceEngine.system);
    expect(scene.voice(tester).phase, VoicePhase.starting);
    await scene.reconnect(tester);
    expect(scene.voice(tester).phase, VoicePhase.starting);
    gate.complete();
    await starting;
    expect(scene.voice(tester).phase, VoicePhase.listening);
    scene.bridge.emit(const VoiceFinal('late start'));
    await tester.pump();
    expect(scene.composer(tester).controller.text, 'late start');
    expect(scene.bridge.calls, isNot(contains('cancel')));
  });

  testWidgets('system final before its start reply retains the lease until native startup settles', (tester) async {
    final scene = await _Scene.mount(tester);
    final gate = scene.bridge.starting = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final starting = scene.voice(tester).start();
    await tester.pump();
    expect(scene.voice(tester).phase, VoicePhase.starting);
    await scene.reconnect(tester);
    scene.bridge.emit(const VoiceFinal('completed before start reply'));
    await tester.pump();
    expect(scene.voice(tester).phase, VoicePhase.idle);
    expect(scene.composer(tester).controller.text, 'completed before start reply');
    final owner = scene.container.read(voiceInputActiveProvider.notifier);
    expect(scene.container.read(voiceInputActiveProvider), isTrue);
    expect(owner.acquire(), isNull);
    expect(scene.bridge.calls, ['permission', 'recognizer']);
    gate.complete();
    await starting;
    await scene.voice(tester).cancel();
    expect(scene.container.read(voiceInputActiveProvider), isFalse);
    final successor = owner.acquire();
    expect(successor, isNotNull);
    await successor!.close();
    expect(scene.bridge.calls, ['permission', 'recognizer']);
  });

  testWidgets('a real host selection change still cancels phone dictation before late results', (tester) async {
    final scene = await _Scene.mount(tester);
    await scene.start(tester);
    scene.bridge.emit(const VoicePartial('old host'));
    await tester.pump();
    scene.container.read(activeHostProvider.notifier).select(HostRef.local);
    await pumpFrames(tester);
    expect(scene.voice(tester).phase, VoicePhase.idle);
    expect(scene.bridge.calls, contains('cancel'));
    expect(scene.container.read(currentSessionProvider), isNull);
    scene.bridge.emit(const VoiceFinal('must not enter the new host'));
    await tester.pump();
    expect(scene.composer(tester).controller.text, isEmpty);
    expect(scene.container.read(draftStoreProvider).drafts['first-chat'], isNull);
  });

  testWidgets('switching host from a new conversation cancels without a session change', (tester) async {
    final scene = await _Scene.mount(tester, session: null);
    await scene.start(tester);
    scene.bridge.emit(const VoicePartial('previous host words'));
    await tester.pump();
    expect(scene.container.read(currentSessionProvider), isNull);
    scene.container.read(activeHostProvider.notifier).select(HostRef.local);
    await pumpFrames(tester);
    expect(scene.container.read(currentSessionProvider), isNull);
    expect(scene.voice(tester).phase, VoicePhase.idle);
    expect(scene.bridge.calls, contains('cancel'));
    scene.bridge.emit(const VoiceFinal('must not enter the new host'));
    await tester.pump();
    expect(scene.composer(tester).controller.text, isEmpty);
    expect(scene.container.read(draftStoreProvider).drafts['new'], isNull);
  });

  testWidgets('a conversation switch still cancels local words owned by the previous draft', (tester) async {
    final scene = await _Scene.mount(tester);
    await scene.start(tester);
    scene.bridge.emit(const VoicePartial('old conversation'));
    await tester.pump();
    scene.container.read(currentSessionProvider.notifier).select('second-chat');
    await pumpFrames(tester);
    scene.bridge.emit(const VoiceFinal('must not enter the second draft'));
    await tester.pump();
    expect(scene.voice(tester).phase, VoicePhase.idle);
    expect(scene.composer(tester).controller.text, isEmpty);
    expect(scene.bridge.calls, contains('cancel'));
    expect(scene.container.read(draftStoreProvider).drafts['first-chat'], isNull);
  });

  testWidgets('engine recording remains attached to its original client after the same-host reconnect', (tester) async {
    final modelReply = Completer<StreamingAsrModel?>();
    addTearDown(() {
      if (!modelReply.isCompleted) modelReply.complete(null);
    });
    final scene = await _Scene.mount(tester, mode: VoiceMode.engine, liveModels: _LiveModels(modelReply));
    await scene.start(tester);
    expect(scene.voice(tester).engine, VoiceEngine.engine);
    final cancelEntered = scene.bridge.cancelEntered = Completer<void>();
    final cancelReply = scene.bridge.cancelReply = Completer<void>();
    addTearDown(() {
      if (!cancelReply.isCompleted) cancelReply.complete();
    });
    await scene.reconnect(tester);
    expect(scene.voice(tester).phase, VoicePhase.idle);
    // Lease close waits for live-word startup before cancelling native capture.
    expect(cancelEntered.isCompleted, isFalse);
    expect(scene.bridge.calls, isNot(contains('cancel')));
    expect(scene.container.read(voiceInputActiveProvider.notifier).acquire(), isNull);
    modelReply.complete(null);
    await tester.pump();
    expect(cancelEntered.isCompleted, isTrue);
    final release = scene.voice(tester).cancel();
    var released = false;
    unawaited(release.then((_) => released = true));
    await tester.pump();
    expect(scene.container.read(voiceInputActiveProvider), isTrue);
    expect(scene.container.read(voiceInputActiveProvider.notifier).acquire(), isNull);
    expect(released, isFalse);
    expect(scene.bridge.calls, contains('cancel'));
    cancelReply.complete();
    await tester.pump();
    await release;
    expect(scene.container.read(voiceInputActiveProvider), isFalse);
    expect(released, isTrue);
    expect(scene.bridge.calls.where((call) => call == 'cancel'), hasLength(1));
    expect(
      scene.backend.wires.values.expand((wire) => wire.calls).where((call) => call.$1 == 'speech/transcribe'),
      isEmpty,
    );
    expect(scene.composer(tester).controller.text, isEmpty);
  });

  testWidgets('a system error after reconnect cannot start engine fallback on the replacement client', (tester) async {
    final scene = await _Scene.mount(tester, mode: VoiceMode.auto);
    await scene.start(tester);
    await scene.reconnect(tester);
    scene.bridge.emit(const VoiceError(2));
    await tester.pump();
    await tester.pump();
    expect(scene.voice(tester).phase, VoicePhase.idle);
    expect(scene.bridge.calls.where((call) => call.startsWith('recorder:')), isEmpty);
    expect(
      scene.backend.wires.values.expand((wire) => wire.calls).where((call) => call.$1.startsWith('speech/')),
      isEmpty,
    );
    expect(scene.composer(tester).controller.text, isEmpty);
  });
}
