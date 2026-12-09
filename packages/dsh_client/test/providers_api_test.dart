// Custom providers (`llm-pi-ai` routes): request shapes match what the
// official Models page sends (`dsh-client-ui-settings-models` 0.2.1-rc.2),
// and the section reads back as typed profiles.

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

const fastMux = MuxOptions(readyTimeout: Duration(seconds: 2), retryCaps: [Duration(milliseconds: 20)]);

Map<String, Object?> ok(Object? value) => {'ok': true, 'value': value};

/// [spec] through JSON text and back, as the Host would store and return it.
ProviderModelSpec jsonRoundTrip(ProviderModelSpec spec) =>
    ProviderModelSpec.fromJson(jsonDecode(jsonEncode(spec.toJson())))!;

Map<String, Object?> fail(String code, String message) => {
  'ok': false,
  'error': {'code': code, 'message': message, 'details': <String, Object?>{}},
};

/// `settings/describe` → `llm-pi-ai` as a 0.2.1-rc.2 Host answers it: the
/// resolved value carries schema defaults, the user layer only what was set.
Map<String, Object?> _piAiView({int revision = 4}) => {
  'ns': 'llm-pi-ai',
  'autoGenerate': true,
  'applies': 'live',
  'secrets': <Object?>[],
  'schema': <String, Object?>{},
  'revision': revision,
  'value': {
    'providers': {
      'custom-mygw': {
        'displayName': 'My Gateway',
        'api': 'openai-completions',
        'baseURL': 'https://gw.example.com/v1',
        'apiKeyEnv': 'CUSTOM_MYGW_API_KEY',
        'models': [
          {
            'id': 'qwen3-coder',
            'name': 'Qwen3 Coder',
            'contextWindow': 262144,
            'maxTokens': 32768,
            'reasoningEfforts': {'off': null, 'high': 'high'},
          },
          {
            'id': 'glm-4.6',
            'input': <Object?>[],
            'compat': {'chatTemplateKwargs': <String, Object?>{}, 'chatTemplateArgs': <String, Object?>{}},
          },
          {'name': 'no id'},
        ],
        'headers': {'X-Team': 'ops', 'bad': 3},
        'defaultContextWindow': 262144,
        'defaultMaxTokens': 32768,
        'defaultInput': ['text'],
      },
      'openai': {
        'apiKeyEnv': 'OPENAI_API_KEY',
        'defaultContextWindow': 262144,
        'modelOverrides': {
          'gpt-6.1-sol': {
            'contextWindow': 1000000,
            'maxTokens': 128000,
            'compat': {'supportsStore': true},
          },
          'dropped-because-value-is-null': null,
        },
      },
      'acme': {'displayName': 'Acme', 'api': 'anthropic-messages', 'baseURL': 'https://acme.example'},
    },
  },
  'user': {
    'providers': {
      'custom-mygw': {'displayName': 'My Gateway'},
      'acme': {'displayName': 'Acme'},
    },
  },
  'base': {
    'providers': {
      'acme': {'displayName': 'Acme'},
    },
  },
};

void main() {
  late FakeDsh host;

  setUp(() async => host = await FakeDsh.start());
  tearDown(() async => host.close());

  Future<DshClient> connect() async {
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token, muxOptions: fastMux);
    addTearDown(client.close);
    return client;
  }

  group('route and key reference rules', () {
    test('route pattern and derived reference follow the official page', () {
      for (final good in ['custom-mygw', 'custom-my-gw-2', 'a', 'acme1']) {
        expect(providerRoutePattern.hasMatch(good), isTrue, reason: good);
      }
      for (final bad in ['', '1abc', 'Custom', 'my--gw', 'gw-', '-gw', 'my_gw', 'my gw']) {
        expect(providerRoutePattern.hasMatch(bad), isFalse, reason: bad);
      }
      expect(deriveProviderKeyRef('custom-mygw'), 'CUSTOM_MYGW_API_KEY');
      expect(deriveProviderKeyRef('custom-my-gw-2'), 'CUSTOM_MY_GW_2_API_KEY');
    });

    test('protocols round-trip their wire names', () {
      expect(ProviderApi.values.map((a) => a.wire), ['openai-completions', 'openai-responses', 'anthropic-messages']);
      expect(ProviderApi.fromWire('anthropic-messages'), ProviderApi.anthropicMessages);
      expect(ProviderApi.fromWire('bedrock'), isNull);
    });
  });

  group('read', () {
    test('providerSettings reads profiles, layers and writability', () async {
      host.handlers['settings/describe'] = (_) => ok({
        'writable': true,
        'namespaces': [
          {'ns': 'permission', 'value': <String, Object?>{}, 'revision': 1},
          _piAiView(),
        ],
      });
      final settings = (await (await connect()).providerSettings())!;
      expect(settings.revision, 4);
      expect(settings.writable, isTrue);
      expect(settings.profiles.map((p) => p.route), ['custom-mygw', 'openai', 'acme']);

      final gw = settings.byRoute('custom-mygw')!;
      expect(gw.label, 'My Gateway');
      expect(gw.protocol, ProviderApi.openaiCompletions);
      expect(gw.baseUrl, 'https://gw.example.com/v1');
      expect(gw.apiKeyEnv, 'CUSTOM_MYGW_API_KEY');
      expect(gw.models.map((m) => m.id), ['qwen3-coder', 'glm-4.6'], reason: 'entries without an id are skipped');
      expect(gw.models.first.label, 'Qwen3 Coder');
      expect(gw.models.last.label, 'glm-4.6');
      expect(gw.models.first.extra, {
        'reasoningEfforts': {'off': null, 'high': 'high'},
      }, reason: 'unmodelled fields ride along');
      expect(gw.headers, {'X-Team': 'ops'});
      expect(gw.handDeclared, isTrue);
      expect(gw.models.first.reasoningEfforts, {'off': null, 'high': 'high'});
      expect(gw.models.first.thinkingLevels, ['off', 'high']);
      expect(gw.models.first.thinks, isTrue);
      expect(gw.models.last.thinks, isFalse);
      expect(gw.defaultContextWindow, 262144, reason: 'the read-back carries the schema defaults');
      expect(gw.defaultMaxTokens, 32768);
      expect(gw.defaultInput, ['text']);

      final openai = settings.byRoute('openai')!;
      expect(openai.handDeclared, isFalse, reason: 'a catalog route narrowed by settings');
      expect(openai.label, 'openai');
      final corrected = openai.modelOverrides['gpt-6.1-sol']!;
      expect(corrected.contextWindow, 1000000, reason: 'a catalog route corrects one model in place');
      expect(corrected.maxTokens, 128000);
      expect(corrected.extra, {
        'compat': {'supportsStore': true},
      }, reason: 'unmodelled override fields ride along');
      expect(
        openai.modelOverrides.keys,
        ['gpt-6.1-sol'],
        reason: 'an override whose value does not read as a dict is skipped',
      );
      expect(settings.byRoute('acme')!.handDeclared, isFalse, reason: 'no models');

      expect(settings.removable('custom-mygw'), isTrue);
      expect(settings.removable('acme'), isFalse, reason: 'the home patch brings it back');
      expect(settings.removable('openai'), isFalse, reason: 'not in the user layer');
    });

    test('null when the Host does not mount the adapter', () async {
      host.handlers['settings/describe'] = (_) => ok({'writable': true, 'namespaces': <Object?>[]});
      expect(await (await connect()).providerSettings(), isNull);
    });
  });

  group('provider User-Agent', () {
    test('reads the effective and configured values for the requested route', () async {
      Map<String, Object?>? sent;
      host.handlers['providerUserAgent/describe'] = (args) {
        sent = args;
        return ok({
          'supported': true,
          'effectiveUserAgent': 'effective-client/2',
          'configuredUserAgent': 'configured-client/1',
        });
      };
      final info = (await (await connect()).providerUserAgent(provider: 'custom-mygw'))!;
      expect(sent, {'provider': 'custom-mygw'});
      expect(info.effectiveUserAgent, 'effective-client/2');
      expect(info.configuredUserAgent, 'configured-client/1');
    });

    test('omitting the route reads the Host default without a provider argument', () async {
      final requests = <Map<String, Object?>>[];
      host.handlers['providerUserAgent/describe'] = (args) {
        requests.add(args);
        return ok({'supported': true, 'effectiveUserAgent': 'dsh-test/1'});
      };
      final client = await connect();
      final info = (await client.providerUserAgent())!;
      expect(info.effectiveUserAgent, 'dsh-test/1');
      expect(info.configuredUserAgent, isNull);
      expect((await client.providerUserAgent(provider: null))!.configuredUserAgent, isNull);
      expect(requests, [<String, Object?>{}, <String, Object?>{}]);
    });

    test('keeps an intentionally empty User-Agent', () async {
      host.handlers['providerUserAgent/describe'] = (_) =>
          ok({'supported': true, 'effectiveUserAgent': '', 'configuredUserAgent': ''});
      final info = (await (await connect()).providerUserAgent(provider: 'custom-mygw'))!;
      expect(info.effectiveUserAgent, isEmpty);
      expect(info.configuredUserAgent, '');
    });

    test('an explicit unsupported response needs no User-Agent fields', () async {
      host.handlers['providerUserAgent/describe'] = (_) => ok({'supported': false});
      expect(await (await connect()).providerUserAgent(), isNull);
    });

    test('a missing HTTP endpoint reports an old Host without retrying', () async {
      expect(await (await connect()).providerUserAgent(provider: 'custom-mygw'), isNull);
      expect(host.rpcCalls.map((call) => call['method']), ['providerUserAgent/describe']);
    });

    for (final code in ['gateway/method-unavailable', 'gateway/invocation-unavailable']) {
      test('a missing Remote endpoint reports unsupported without retrying: $code', () async {
        host.handlers['providerUserAgent/describe'] = (_) => fail(code, 'synthetic missing endpoint');
        expect(await (await connect()).providerUserAgent(), isNull);
        expect(host.rpcCalls.map((call) => call['method']), ['providerUserAgent/describe']);
      });
    }

    for (final code in [
      'remote-access/denied',
      'METHOD_NOT_ALLOWED',
      'gateway/arguments-invalid',
      'gateway/definition-unavailable',
      'gateway/service-unavailable',
      'gateway/context-unavailable',
      'providerUserAgent/unavailable',
    ]) {
      test('other Host errors surface without retrying: $code', () async {
        host.handlers['providerUserAgent/describe'] = (_) => fail(code, 'synthetic refusal');
        await expectLater(
          (await connect()).providerUserAgent(provider: 'custom-mygw'),
          throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', code)),
        );
        expect(host.rpcCalls.map((call) => call['method']), ['providerUserAgent/describe']);
      });
    }

    for (final failure in [
      const DshHttpException(401, 'synthetic expired login'),
      const DshHttpException(403, 'synthetic forbidden request'),
      const DshHttpException(503, 'synthetic unavailable Host'),
      const DshTransportException('synthetic connection failure'),
      const DshClosedException(),
    ]) {
      test('carrier failures surface unchanged without retrying: $failure', () async {
        final carrier = _ProviderUserAgentFailureCarrier(failure);
        final client = DshClient.withCarrier(carrier);
        addTearDown(client.close);
        await expectLater(client.providerUserAgent(), throwsA(same(failure)));
        expect(carrier.calls, 1);
      });
    }

    test('malformed descriptions fail instead of reporting an old Host', () async {
      final client = await connect();
      final replies = <Object?>[
        null,
        <Object?>[],
        'unsupported',
        <String, Object?>{},
        {'effectiveUserAgent': 'synthetic/1'},
        {'supported': 'false'},
        {'supported': 'true', 'effectiveUserAgent': 'synthetic/1'},
        {'supported': true},
        {'supported': true, 'effectiveUserAgent': null},
        {'supported': true, 'effectiveUserAgent': 1},
        {'supported': true, 'effectiveUserAgent': 'synthetic/1', 'configuredUserAgent': 1},
      ];
      for (final reply in replies) {
        host.handlers['providerUserAgent/describe'] = (_) => ok(reply);
        await expectLater(client.providerUserAgent(), throwsA(isA<DshProtocolException>()), reason: '$reply');
      }
      expect(host.rpcCalls.map((call) => call['method']), List.filled(replies.length, 'providerUserAgent/describe'));
    });
  });

  group('write', () {
    late List<Map<String, Object?>> mutations;

    setUp(() {
      mutations = [];
      host.handlers['settings/mutate'] = (args) {
        mutations.add(args);
        return ok(_piAiView(revision: 5));
      };
    });

    test('saveProvider sets the whole profile at providers.<route>', () async {
      final client = await connect();
      final result = await client.saveProvider(
        const ProviderProfile(
          route: 'custom-mygw',
          displayName: 'My Gateway',
          api: 'openai-completions',
          baseUrl: 'https://gw.example.com/v1',
          apiKeyEnv: 'CUSTOM_MYGW_API_KEY',
          models: [
            ProviderModelSpec(id: 'qwen3-coder', name: 'Qwen3 Coder', contextWindow: 262144, maxTokens: 32768),
            ProviderModelSpec(id: 'glm-4.6', input: ['text', 'image']),
          ],
        ),
        expectedRevision: 4,
      );
      expect(mutations.single, {
        'ns': 'llm-pi-ai',
        'ops': [
          {
            'op': 'set',
            'path': ['providers', 'custom-mygw'],
            'value': {
              'displayName': 'My Gateway',
              'api': 'openai-completions',
              'baseURL': 'https://gw.example.com/v1',
              'apiKeyEnv': 'CUSTOM_MYGW_API_KEY',
              'models': [
                {'id': 'qwen3-coder', 'name': 'Qwen3 Coder', 'contextWindow': 262144, 'maxTokens': 32768},
                {
                  'id': 'glm-4.6',
                  'input': ['text', 'image'],
                },
              ],
            },
          },
        ],
        'expectedRevision': 4,
      });
      expect(result.revision, 5);
      expect(result.byRoute('custom-mygw'), isNotNull);
    });

    test('updateProvider writes only the given fields, in one mutate', () async {
      final client = await connect();
      await client.updateProvider(
        'custom-mygw',
        displayName: 'Gateway',
        api: ProviderApi.anthropicMessages,
        baseUrl: 'https://gw.example.com',
        models: const [
          ProviderModelSpec(
            id: 'qwen3-coder',
            extra: {
              'reasoningEfforts': {'off': null, 'high': 'high'},
            },
          ),
        ],
      );
      expect(mutations.single, {
        'ns': 'llm-pi-ai',
        'ops': [
          {
            'op': 'set',
            'path': ['providers', 'custom-mygw', 'displayName'],
            'value': 'Gateway',
          },
          {
            'op': 'set',
            'path': ['providers', 'custom-mygw', 'api'],
            'value': 'anthropic-messages',
          },
          {
            'op': 'set',
            'path': ['providers', 'custom-mygw', 'baseURL'],
            'value': 'https://gw.example.com',
          },
          {
            'op': 'set',
            'path': ['providers', 'custom-mygw', 'models'],
            'value': [
              {
                'reasoningEfforts': {'off': null, 'high': 'high'},
                'id': 'qwen3-coder',
              },
            ],
          },
        ],
      });
      expect(() => client.updateProvider('custom-mygw'), throwsArgumentError);
    });

    for (final headers in [
      <String, String>{'x-opencode-session': 'synthetic-route'},
      <String, String>{},
    ]) {
      test('updateProvider replaces the header map, including an explicit empty map: $headers', () async {
        await (await connect()).updateProvider('custom-mygw', headers: headers, expectedRevision: 4);
        expect(mutations.single, {
          'ns': 'llm-pi-ai',
          'ops': [
            {
              'op': 'set',
              'path': ['providers', 'custom-mygw', 'headers'],
              'value': headers,
            },
          ],
          'expectedRevision': 4,
        });
      });
    }

    test('removeProvider unsets the route', () async {
      await (await connect()).removeProvider('custom-mygw', expectedRevision: 4);
      expect(mutations.single, {
        'ns': 'llm-pi-ai',
        'ops': [
          {
            'op': 'unset',
            'path': ['providers', 'custom-mygw'],
          },
        ],
        'expectedRevision': 4,
      });
    });

    test('setModelOverride writes one entry, the model id in the path', () async {
      final client = await connect();
      await client.setModelOverride(
        'openai-codex',
        'gpt-6.1-sol',
        const ModelOverride(contextWindow: 1000000),
        expectedRevision: 4,
      );
      expect(mutations.single, {
        'ns': 'llm-pi-ai',
        'ops': [
          {
            'op': 'set',
            'path': ['providers', 'openai-codex', 'modelOverrides', 'gpt-6.1-sol'],
            'value': {'contextWindow': 1000000},
          },
        ],
        'expectedRevision': 4,
      });
      expect(
        () => client.setModelOverride('openai-codex', '  ', const ModelOverride(contextWindow: 1)),
        throwsArgumentError,
      );
    });

    test('clearModelOverride unsets one entry, or the whole dict when it was the last', () async {
      final client = await connect();
      await client.clearModelOverride('openai-codex', 'gpt-6.1-sol');
      await client.clearModelOverride('openai-codex', 'gpt-6.1-sol', last: true);
      expect(mutations, [
        {
          'ns': 'llm-pi-ai',
          'ops': [
            {
              'op': 'unset',
              'path': ['providers', 'openai-codex', 'modelOverrides', 'gpt-6.1-sol'],
            },
          ],
        },
        {
          'ns': 'llm-pi-ai',
          'ops': [
            {
              'op': 'unset',
              'path': ['providers', 'openai-codex', 'modelOverrides'],
            },
          ],
        },
      ]);
    });

    test('invalid routes never reach the wire', () async {
      final client = await connect();
      expect(() => client.saveProvider(const ProviderProfile(route: 'My GW')), throwsArgumentError);
      expect(() => client.removeProvider('1x'), throwsArgumentError);
      expect(mutations, isEmpty);
    });

    test('a refused write surfaces the Host code', () async {
      host.handlers['settings/mutate'] = (_) => fail('settings/conflict', 'stale revision');
      final client = await connect();
      await expectLater(
        client.removeProvider('custom-mygw', expectedRevision: 1),
        throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'settings/conflict')),
      );
    });

    test('the key goes to credentials/set under the profile reference', () async {
      Map<String, Object?>? stored;
      host.handlers['credentials/set'] = (args) {
        stored = args;
        return ok(null);
      };
      await (await connect()).setProviderKey('sk-gw-123', ref: deriveProviderKeyRef('custom-mygw'));
      expect(stored, {'ref': 'CUSTOM_MYGW_API_KEY', 'value': 'sk-gw-123'});
    });
  });

  group('model entries', () {
    const plain = ProviderModelSpec(
      id: 'glm-4.6',
      contextWindow: 200000,
      extra: {
        'compat': {'supportsStore': false},
      },
    );

    test('thinking levels write in escalation order, each sending its own name, off nothing', () {
      final spec = plain.withReasoningEfforts(['high', 'off', 'low', 'max']);
      expect(spec.toJson(), {
        'compat': {'supportsStore': false},
        'reasoningEfforts': {'off': null, 'low': 'low', 'high': 'high', 'max': 'max'},
        'id': 'glm-4.6',
        'contextWindow': 200000,
      });
      expect(spec.thinkingLevels, ['off', 'low', 'high', 'max']);
      expect(spec.thinks, isTrue);
      expect(jsonRoundTrip(spec).reasoningEfforts, {
        'off': null,
        'low': 'low',
        'high': 'high',
        'max': 'max',
      }, reason: 'read back as written');
    });

    test('a level kept keeps the value configured for it; one dropped is gone', () {
      const custom = ProviderModelSpec(
        id: 'gpt-5.2',
        extra: {
          'reasoningEfforts': {'off': 'none', 'medium': 'medium', 'max': 'xhigh'},
        },
      );
      expect(custom.withReasoningEfforts(['off', 'max', 'high']).toJson()['reasoningEfforts'], {
        'off': 'none',
        'high': 'high',
        'max': 'xhigh',
      });
    });

    test('no levels drops the field, but an explicit false stays', () {
      final thinking = plain.withReasoningEfforts(['off', 'high']);
      expect(thinking.withReasoningEfforts(const []).toJson(), plain.toJson());
      expect(thinking.withReasoningEfforts(null).toJson().containsKey('reasoningEfforts'), isFalse);

      const nonReasoning = ProviderModelSpec(id: 'kimi', extra: {'reasoningEfforts': false});
      expect(nonReasoning.reasoningEfforts, isNull);
      expect(nonReasoning.thinks, isFalse);
      expect(nonReasoning.withReasoningEfforts(null).toJson(), {'reasoningEfforts': false, 'id': 'kimi'});
      expect(nonReasoning.withReasoningEfforts(['low']).toJson(), {
        'reasoningEfforts': {'low': 'low'},
        'id': 'kimi',
      });
      expect(nonReasoning.withReasoningEfforts(['low']).withReasoningEfforts(null).toJson(), {
        'id': 'kimi',
      }, reason: 'the false was replaced by the dict, so turning thinking off again drops the field');
    });

    test('a level the adapter does not know is dropped on read, so an imported route still validates', () {
      final imported = ProviderModelSpec.fromJson(const {
        'id': 'glm-5.3-flash',
        'reasoningEfforts': {'none': 'none', 'minimal': 'minimal', 'max': 'max'},
      })!;
      expect(imported.toJson()['reasoningEfforts'], {
        'minimal': 'minimal',
        'max': 'max',
      }, reason: 'none is not a level dsh-llm-pi-ai accepts');
      expect(imported.thinkingLevels, ['minimal', 'max']);
      expect(imported.thinks, isTrue);

      final unknownOnly = ProviderModelSpec.fromJson(const {
        'id': 'x',
        'reasoningEfforts': {'none': 'none'},
      })!;
      expect(unknownOnly.toJson()['reasoningEfforts'], false);
      expect(unknownOnly.thinkingLevels, isEmpty);
      expect(unknownOnly.thinks, isFalse);
    });

    test('empty and off-only imported declarations disable thinking without inheriting catalog levels', () {
      for (final raw in [
        <String, Object?>{},
        {'off': null},
        {'none': 'none', 'off': 'none'},
      ]) {
        final imported = ProviderModelSpec.fromJson({'id': 'catalog-model', 'reasoningEfforts': raw})!;
        expect(imported.toJson()['reasoningEfforts'], false, reason: '$raw');
        expect(imported.thinks, isFalse);
        expect(jsonRoundTrip(imported).toJson(), imported.toJson(), reason: 'repeated editing stays valid');
      }
    });

    test('selecting only off or unknown levels never writes a map the adapter rejects', () {
      for (final selected in [
        ['off'],
        ['off', 'none'],
        ['none'],
      ]) {
        final edited = plain.withReasoningEfforts(selected);
        expect(edited.toJson()['reasoningEfforts'], false, reason: '$selected');
        expect(edited.thinks, isFalse);
      }
    });

    test('only off is not thinking; an unreadable dict reads as none and still rides along', () {
      expect(plain.withReasoningEfforts(['off']).thinks, isFalse);
      const odd = ProviderModelSpec(
        id: 'x',
        extra: {
          'reasoningEfforts': {'high': 3},
        },
      );
      expect(odd.reasoningEfforts, isNull);
      expect(odd.toJson()['reasoningEfforts'], {'high': 3});
    });

    test('images: the entry\'s own input, else the route default', () {
      expect(const ProviderModelSpec(id: 'a').acceptsImages(), isFalse);
      expect(const ProviderModelSpec(id: 'a', input: []).acceptsImages(routeDefault: ['text', 'image']), isTrue);
      expect(const ProviderModelSpec(id: 'a', input: ['text']).acceptsImages(routeDefault: ['text', 'image']), isFalse);
      expect(const ProviderModelSpec(id: 'a', input: ['text', 'image']).acceptsImages(), isTrue);
    });

    test('a profile built here writes no route defaults; one read back keeps them', () {
      const built = ProviderProfile(route: 'custom-a', api: 'openai-completions', baseUrl: 'https://a.example/v1');
      expect(built.toJson().keys, isNot(contains('defaultContextWindow')));
      final read = ProviderProfile.fromJson('custom-a', {
        'api': 'openai-completions',
        'defaultContextWindow': 131072,
        'defaultMaxTokens': 8192,
        'defaultInput': ['text', 'image'],
      });
      expect(read.defaultContextWindow, 131072);
      expect(read.defaultMaxTokens, 8192);
      expect(read.defaultInput, ['text', 'image']);
      expect(read.toJson()['defaultInput'], ['text', 'image']);
    });

    test('a model override round-trips and can be cleared field by field', () {
      const override = ModelOverride(
        contextWindow: 1000000,
        extra: {
          'reasoningEfforts': {'low': 'low'},
        },
      );
      expect(override.isEmpty, isFalse);
      expect(override.toJson(), {
        'reasoningEfforts': {'low': 'low'},
        'contextWindow': 1000000,
      }, reason: 'the id is the dict key, never a field');
      final back = ModelOverride.fromJson(jsonDecode(jsonEncode(override.toJson())))!;
      expect(back.contextWindow, 1000000);
      expect(back.extra, {'reasoningEfforts': {'low': 'low'}});

      final cleared = override.withContextWindow(null);
      expect(cleared.contextWindow, isNull);
      expect(cleared.toJson().containsKey('contextWindow'), isFalse);
      expect(cleared.extra, {'reasoningEfforts': {'low': 'low'}}, reason: 'other fields stay');
      expect(const ModelOverride().isEmpty, isTrue);
    });

    test('thinking levels are the adapter\'s, in its order', () {
      expect(piAiThinkingLevels, ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']);
      expect(piAiDefaultContextWindow, 1000000);
      expect(piAiDefaultMaxTokens, 128000);
    });
  });

  group('thinking mode', () {
    test('each mode writes exactly its own boolean switch and reads it back', () {
      expect(ThinkingMode.native.compatKey, isNull);
      expect(ThinkingMode.codex.compatKey, 'supportsMidConvoEffort');
      expect(ThinkingMode.adaptive.compatKey, 'forceAdaptiveThinking');

      final spec = ProviderModelSpec(
        id: 'claude-sonnet-5-5',
        contextWindow: 200000,
        extra: {
          'compat': {
            'supportsTemperature': false,
            'chatTemplateKwargs': {'enable_thinking': true},
          },
          'reasoningEfforts': {'off': null, 'high': 'high'},
        },
      );
      for (final mode in ThinkingMode.values) {
        final edited = spec.withThinkingMode(mode);
        expect(edited.thinkingMode, mode, reason: '$mode reads back');
        expect(edited.id, 'claude-sonnet-5-5');
        expect(edited.contextWindow, 200000);
        final compat = edited.toJson()['compat'] as Map<String, Object?>;
        expect(compat['supportsTemperature'], isFalse, reason: 'other compat keys stay: $mode');
        expect(compat['chatTemplateKwargs'], {'enable_thinking': true});
        expect(edited.toJson()['reasoningEfforts'], {'off': null, 'high': 'high'}, reason: 'other extra keys stay');
        for (final other in ThinkingMode.values) {
          final key = other.compatKey;
          if (key == null) continue;
          if (other == mode) {
            expect(compat[key], isTrue, reason: '$mode sets $key');
          } else {
            expect(compat.containsKey(key), isFalse, reason: '$mode clears $key');
          }
        }
      }
    });

    test('adaptive wins when both switches are declared, and only boolean true counts', () {
      expect(ThinkingMode.of(null), ThinkingMode.native);
      expect(ThinkingMode.of(const <String, Object?>{}), ThinkingMode.native);
      expect(ThinkingMode.of(const {'supportsMidConvoEffort': true}), ThinkingMode.codex);
      expect(ThinkingMode.of(const {'forceAdaptiveThinking': true}), ThinkingMode.adaptive);
      expect(
        ThinkingMode.of(const {'supportsMidConvoEffort': true, 'forceAdaptiveThinking': true}),
        ThinkingMode.adaptive,
      );
      expect(
        ThinkingMode.of(const {'forceAdaptiveThinking': 'true', 'supportsMidConvoEffort': 1}),
        ThinkingMode.native,
        reason: 'the schema is boolean; a string or number is not an enabled switch',
      );
    });

    test('switching modes clears the other managed switch and never keeps both', () {
      final adaptive = const ProviderModelSpec(id: 'm').withThinkingMode(ThinkingMode.adaptive);
      expect(adaptive.extra['compat'], {'forceAdaptiveThinking': true});
      final codex = adaptive.withThinkingMode(ThinkingMode.codex);
      expect(codex.thinkingMode, ThinkingMode.codex);
      expect(codex.extra['compat'], {'supportsMidConvoEffort': true});
      expect(codex.withThinkingMode(ThinkingMode.adaptive).thinkingMode, ThinkingMode.adaptive);
    });

    test('an emptied compat is removed, unrelated extra fields survive, and the original is untouched', () {
      final spec = ProviderModelSpec(
        id: 'm',
        extra: {
          'compat': {'supportsMidConvoEffort': true},
          'headers': {'X-Test': '1'},
        },
      );
      final native = spec.withThinkingMode(ThinkingMode.native);
      expect(native.extra, {
        'headers': {'X-Test': '1'},
      });
      expect(native.toJson(), {
        'headers': {'X-Test': '1'},
        'id': 'm',
      });
      expect(spec.extra['compat'], {'supportsMidConvoEffort': true}, reason: 'the source entry is not mutated');

      expect(withThinkingMode(const {'id': 'm'}, ThinkingMode.native), {'id': 'm'});
      expect(withThinkingMode(const {'id': 'm'}, ThinkingMode.codex), {
        'id': 'm',
        'compat': {'supportsMidConvoEffort': true},
      });
      expect(
        withThinkingMode(const {
          'compat': {'supportsTemperature': true},
        }, ThinkingMode.adaptive),
        {
          'compat': {'supportsTemperature': true, 'forceAdaptiveThinking': true},
        },
      );
    });

    test('a model override carries its mode through the same edit and keeps its other fields', () {
      const override = ModelOverride(
        contextWindow: 1000000,
        extra: {
          'compat': {'supportsStore': true},
          'reasoningEfforts': {'low': 'low'},
        },
      );
      final adaptive = override.withThinkingMode(ThinkingMode.adaptive);
      expect(adaptive.thinkingMode, ThinkingMode.adaptive);
      expect(adaptive.contextWindow, 1000000);
      expect(adaptive.toJson(), {
        'compat': {'supportsStore': true, 'forceAdaptiveThinking': true},
        'reasoningEfforts': {'low': 'low'},
        'contextWindow': 1000000,
      });
      final onlySwitch = const ModelOverride(
        extra: {
          'compat': {'supportsMidConvoEffort': true},
        },
      );
      expect(onlySwitch.thinkingMode, ThinkingMode.codex);
      expect(onlySwitch.withThinkingMode(ThinkingMode.native).isEmpty, isTrue, reason: 'nothing is left to override');
    });

    test('JSON round trip keeps the mode', () {
      for (final mode in ThinkingMode.values) {
        final spec = jsonRoundTrip(const ProviderModelSpec(id: 'm').withThinkingMode(mode));
        expect(spec.thinkingMode, mode, reason: '$mode');
        final override = ModelOverride.fromJson(
          jsonDecode(jsonEncode(const ModelOverride(contextWindow: 1).withThinkingMode(mode).toJson())),
        )!;
        expect(override.thinkingMode, mode);
        expect(override.contextWindow, 1);
      }
    });
  });

  group('discovery', () {
    test('a draft sends settingsNs and the probe request', () async {
      Map<String, Object?>? sent;
      host.handlers['llm/discoverModels'] = (args) {
        sent = args;
        return ok([
          {'id': 'qwen3-coder', 'name': 'Qwen3 Coder', 'contextWindow': 262144, 'maxTokens': 65536},
          {
            'id': 'glm-4.6',
            'name': 'glm-4.6',
            'inputModalities': ['text', 'image'],
          },
          {'name': 'no id'},
        ]);
      };
      final models = await (await connect()).discoverModels(
        baseUrl: 'https://gw.example.com/v1',
        api: ProviderApi.openaiCompletions,
        apiKey: 'sk-draft',
      );
      expect(sent, {
        'settingsNs': 'llm-pi-ai',
        'request': {'baseURL': 'https://gw.example.com/v1', 'api': 'openai-completions', 'apiKey': 'sk-draft'},
      });
      expect(models.map((m) => m.id), ['qwen3-coder', 'glm-4.6']);
      expect(models.first.toSpec().toJson(), {
        'id': 'qwen3-coder',
        'name': 'Qwen3 Coder',
        'contextWindow': 262144,
        'maxTokens': 65536,
      });
      expect(models.last.toSpec().toJson(), {
        'id': 'glm-4.6',
        'input': ['text', 'image'],
      }, reason: 'a name equal to the id is dropped');
    });

    test('a configured route sends only what the draft has (stored key)', () async {
      Map<String, Object?>? sent;
      host.handlers['llm/discoverModels'] = (args) {
        sent = args;
        return ok(<Object?>[]);
      };
      await (await connect()).discoverModels(provider: 'custom-mygw', baseUrl: 'https://gw.example.com/v1');
      expect(sent, {
        'settingsNs': 'llm-pi-ai',
        'request': {'provider': 'custom-mygw', 'baseURL': 'https://gw.example.com/v1'},
      });
    });

    for (final (headers, wire) in [
      (
        <String, String>{'x-opencode-session': 'synthetic-draft'},
        [
          {'name': 'x-opencode-session', 'value': 'synthetic-draft'},
        ],
      ),
      (<String, String>{}, <Map<String, String>>[]),
    ]) {
      test('discovery sends a one-shot replacement header map: $headers', () async {
        final requests = <Map<String, Object?>>[];
        host.handlers['llm/discoverModelsWithHeaders'] = (args) {
          requests.add(args);
          return ok(<Object?>[]);
        };
        await (await connect()).discoverModels(
          provider: 'custom-mygw',
          baseUrl: 'https://gw.example.com/v1',
          headers: headers,
        );
        expect(requests, [
          {
            'settingsNs': 'llm-pi-ai',
            'request': {'provider': 'custom-mygw', 'baseURL': 'https://gw.example.com/v1', 'headers': wire},
          },
        ]);
      });
    }

    test('a Host rejection does not retry discovery without draft headers', () async {
      final requests = <Map<String, Object?>>[];
      host.handlers['llm/discoverModelsWithHeaders'] = (args) {
        requests.add(args);
        return fail('llm/model-discovery-rejected', 'synthetic rejection');
      };
      final client = await connect();
      await expectLater(
        client.discoverModels(
          baseUrl: 'https://gw.example.com/v1',
          headers: const {'x-opencode-session': 'synthetic-draft'},
        ),
        throwsA(isA<DshRemoteException>()),
      );
      expect(requests, hasLength(1));
      expect((requests.single['request'] as Map)['headers'], [
        {'name': 'x-opencode-session', 'value': 'synthetic-draft'},
      ]);
    });

    test('an old Host rejects explicit headers without falling back to headerless discovery', () async {
      var legacyCalls = 0;
      var headerCalls = 0;
      host.handlers['llm/discoverModels'] = (_) {
        legacyCalls++;
        return ok(<Object?>[]);
      };
      host.handlers['llm/discoverModelsWithHeaders'] = (_) {
        headerCalls++;
        return fail('remote/method-not-found', 'Header-aware discovery is unavailable');
      };
      final client = await connect();
      await client.discoverModels(baseUrl: 'https://gw.example.com/v1');
      await client.discoverModels(provider: 'custom-mygw', headers: null);
      expect(legacyCalls, 2);
      for (final headers in [
        <String, String>{'x-route': 'draft'},
        <String, String>{},
      ]) {
        await expectLater(
          client.discoverModels(baseUrl: 'https://gw.example.com/v1', headers: headers),
          throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'remote/method-not-found')),
        );
      }
      expect(headerCalls, 2);
      expect(legacyCalls, 2, reason: 'explicit headers never disappear in a fallback request');
    });

    test('listConfigurableProviders keeps diagnostics', () async {
      host.handlers['llm/listConfigurableProviders'] = (_) => ok([
        {
          'provider': 'custom-mygw',
          'displayName': 'My Gateway',
          'settingsNs': 'llm-pi-ai',
          'settingsPath': ['providers', 'custom-mygw'],
          'declared': true,
          'error': 'llm-pi-ai: provider "custom-mygw" model "x" …',
        },
        {'displayName': 'no provider'},
      ]);
      final list = await (await connect()).listConfigurableProviders();
      expect(list.single.provider, 'custom-mygw');
      expect(list.single.settingsPath, ['providers', 'custom-mygw']);
      expect(list.single.declared, isTrue);
      expect(list.single.error, contains('custom-mygw'));
    });
  });
}

class _ProviderUserAgentFailureCarrier extends DshCarrier {
  _ProviderUserAgentFailureCarrier(this.failure);

  final DshException failure;
  int calls = 0;

  @override
  String get kind => 'test';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls++;
    throw failure;
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => Future.error(const DshTransportException('no mux'));

  @override
  Future<void> close() async {}
}
