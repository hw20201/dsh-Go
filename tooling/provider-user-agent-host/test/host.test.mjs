import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { once } from 'node:events'
import test from 'node:test'
import {
  Context, TypertRegistry, TypertGatewayService, PiAiAdapter, resolveProfiles, LlmRuntime,
  discoverModels, userAgent, describeProviderUserAgent, registerProviderUserAgent,
} from '../.test/host.mjs'
import { overlaySource } from '../build.mjs'

const APIS = ['openai-completions', 'openai-responses', 'anthropic-messages']
const LOCAL_KEY = 'synthetic-local-test-key'

async function captureServer(t) {
  const requests = []
  const server = createServer(async (request, response) => {
    for await (const _chunk of request) { /* drain a real SDK request */ }
    requests.push({
      method: request.method, path: request.url,
      userAgent: request.headers['user-agent'], marker: request.headers['x-route-marker'],
      authorization: request.headers.authorization, apiKey: request.headers['x-api-key'],
    })
    response.setHeader('content-type', 'application/json')
    if (request.method === 'GET') {
      response.end(JSON.stringify({ data: [{ id: 'capture-model', object: 'model' }] }))
    } else {
      // A terminal 400 exercises the complete SDK HTTP path without fabricating
      // protocol-specific completion streams or permitting SDK retries.
      response.statusCode = 400
      response.end(JSON.stringify({ type: 'error', error: { type: 'invalid_request_error', message: 'capture-only' } }))
    }
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  t.after(async () => {
    server.closeAllConnections()
    await new Promise((resolve, reject) => server.close(error => error ? reject(error) : resolve()))
  })
  return { requests, origin: `http://127.0.0.1:${server.address().port}` }
}

function route(api, baseURL, headers) {
  return {
    api, baseURL, headers,
    models: [{ id: 'capture-model', name: 'Capture', contextWindow: 4096, maxTokens: 128, input: ['text'], reasoning: false }],
  }
}

function adapterFor(providers, prepareHeaders) {
  let previous
  let profiles
  return new PiAiAdapter({
    profiles: () => {
      const current = providers()
      if (current !== previous) {
        previous = current
        profiles = resolveProfiles(current)
      }
      return profiles
    },
    resolveApiKey: async () => LOCAL_KEY,
    auth: {
      credentials: { get: async () => undefined, set: async () => {}, delete: async () => {}, list: async () => [] },
      authContext: { env: () => undefined, fileExists: async () => false },
    },
    prepareHeaders,
  })
}

async function inference(adapter, provider, extra = {}) {
  const chunks = []
  for await (const chunk of adapter.stream({
    provider, model: 'capture-model', messages: [{ role: 'user', content: [{ type: 'text', text: 'ping' }] }],
    maxTokens: 1, signal: AbortSignal.timeout(10_000), ...extra,
  })) chunks.push(chunk)
  // pi-ai reports HTTP failures as terminal error chunks rather than throwing.
  const terminal = chunks.at(-1)
  assert.equal(terminal?.type, 'finish')
  assert.equal(terminal.reason.kind, 'error')
  assert.match(terminal.reason.failure.message, /capture-only/)
}

async function discovery(providers, provider) {
  const profile = providers()[provider]
  const models = await discoverModels({
    provider, api: profile.api, baseURL: profile.baseURL, signal: AbortSignal.timeout(10_000),
  }, () => ({ headers: profile.headers, resolveApiKey: async () => LOCAL_KEY }))
  assert.equal(models[0].id, 'capture-model')
}

for (const api of APIS) {
  test(`${api}: actual inference and discovery share route UA, empty, normalization and clear behavior`, async t => {
    const { origin, requests } = await captureServer(t)
    const provider = `capture-${api}`
    let providers = { [provider]: route(api, `${origin}/${provider}/v1`, { 'UsEr-AgEnT': 'Route Client/1', 'x-route-marker': provider }) }
    const get = () => providers
    const adapter = adapterFor(get, (_request, headers) => {
      // The existing waterfall still runs, while saved route policy owns UA.
      headers.set('user-agent', 'listener/should-not-win')
      return headers
    })
    const variants = ['Route Client/1', '', ' \t ', '  padded-client/2  ', undefined]
    for (const [index, configured] of variants.entries()) {
      providers = { [provider]: { ...providers[provider], headers: {
        'x-route-marker': provider,
        ...(configured === undefined ? {} : { 'UsEr-AgEnT': configured }),
      } } }
      const description = describeProviderUserAgent(get, provider)
      const expected = configured === undefined ? userAgent() : configured.trim()
      assert.equal(description.effectiveUserAgent, expected)
      assert.equal(description.configuredUserAgent, configured === undefined ? undefined : expected)
      await inference(adapter, provider, { purpose: index % 2 ? 'auxiliary' : 'agent' })
      await discovery(get, provider)
      const pair = requests.slice(-2)
      assert.equal(pair.length, 2)
      assert.deepEqual(pair.map(request => request.method), ['POST', 'GET'])
      for (const request of pair) {
        assert.equal(request.userAgent, expected)
        assert.equal(request.marker, provider)
      }
    }
    assert.equal(requests.length, variants.length * 2)
    assert.equal(describeProviderUserAgent(get).effectiveUserAgent, userAgent())
  })
}

test('parallel routes and subsequent calls do not share mutable request headers', async t => {
  const { origin, requests } = await captureServer(t)
  let providers = {
    first: route('openai-completions', `${origin}/first/v1`, { 'USER-AGENT': 'first/1', 'x-route-marker': 'first' }),
    second: route('anthropic-messages', `${origin}/second/v1`, { 'user-agent': 'second/1', 'x-route-marker': 'second' }),
  }
  const get = () => providers
  const adapter = adapterFor(get)
  await Promise.all(Array.from({ length: 6 }, (_, index) => Promise.all([
    inference(adapter, index % 2 ? 'first' : 'second', { sessionId: `capture-session-${index}` }),
    discovery(get, index % 2 ? 'second' : 'first'),
  ])))
  for (const request of requests) assert.equal(request.userAgent, `${request.marker}/1`)
  assert.equal(requests.length, 12)
  providers = { ...providers, first: { ...providers.first, headers: { 'User-Agent': 'first/2', 'x-route-marker': 'first' } } }
  assert.equal(describeProviderUserAgent(get, 'first').effectiveUserAgent, 'first/2')
  await Promise.all([inference(adapter, 'first'), inference(adapter, 'second'), discovery(get, 'first')])
  for (const request of requests.slice(-3)) {
    assert.equal(request.userAgent, request.marker === 'first' ? 'first/2' : 'second/1')
  }
})

test('query validates only its UA, excludes secrets, and errors without echoing rejected values', () => {
  const secret = 'synthetic-secret-do-not-echo'
  let providers = { safe: { headers: { Authorization: `Bearer ${secret}`, Cookie: secret, 'User-Agent': 'safe/1' } } }
  const get = () => providers
  const description = describeProviderUserAgent(get, 'safe')
  assert.deepEqual(description, { supported: true, provider: 'safe', effectiveUserAgent: 'safe/1', configuredUserAgent: 'safe/1' })
  assert.equal(JSON.stringify(description).includes(secret), false)
  assert.throws(() => describeProviderUserAgent(get, 'unknown'), error => error.code === 'provider-user-agent/provider-unavailable')
  providers = { safe: { headers: { 'User-Agent': `bad\n${secret}`, Authorization: secret } } }
  assert.throws(() => describeProviderUserAgent(get, 'safe'), error => {
    assert.equal(error.message, 'Invalid provider User-Agent header')
    assert.equal(String(error).includes(secret), false)
    assert.equal(error.cause, undefined)
    return true
  })
})

test('strict Gateway RPC accepts omitted/named provider, rejects bad args and unregisters with plugin scope', async t => {
  const ctx = new Context()
  new TypertRegistry(ctx)
  const gateway = new TypertGatewayService(ctx, {})
  let providers = { named: { headers: { 'User-Agent': 'named/1' } } }
  const scope = ctx.plugin({
    name: 'test-provider-user-agent',
    apply(pluginCtx) { registerProviderUserAgent(pluginCtx, () => providers) },
  })
  await scope
  t.after(() => ctx.fiber.dispose())
  const peer = { id: 'capture-owner', ctx, principal: { kind: 'owner' }, signal: new AbortController().signal, interactions: 'none', dispose: async () => {} }
  const invoke = args => gateway.invoke({ namespace: 'providerUserAgent', method: 'describe', args, peer })
  assert.equal((await invoke({})).effectiveUserAgent, userAgent())
  assert.equal((await invoke({ provider: 'named' })).configuredUserAgent, 'named/1')
  providers = { named: { headers: { 'User-Agent': '' } } }
  assert.equal((await invoke({ provider: 'named' })).configuredUserAgent, '')
  await assert.rejects(invoke({ provider: 42 }), error => error.code === 'gateway/input-invalid')
  await assert.rejects(invoke({ provider: 'named', headers: {} }), error => error.code === 'gateway/arguments-invalid')
  await assert.rejects(invoke({ provider: 'unknown' }), error => error.code === 'provider-user-agent/provider-unavailable')
  await scope.dispose()
  await assert.rejects(invoke({}), error => error.code === 'gateway/definition-unavailable')
})

test('Gateway draft discovery sends new, edited and cleared headers with the original LLM lifecycle', async t => {
  const { origin, requests } = await captureServer(t)
  const ctx = new Context()
  new TypertRegistry(ctx)
  const llm = new LlmRuntime(ctx)
  const gateway = new TypertGatewayService(ctx, {})
  let keyReads = 0
  const stored = () => ({
    headers: { 'User-Agent': 'saved/1', 'x-route-marker': 'saved' },
    resolveApiKey: async () => { keyReads++; return LOCAL_KEY },
  })
  const scope = ctx.plugin({
    name: 'test-header-aware-discovery',
    apply(pluginCtx) {
      registerProviderUserAgent(pluginCtx, () => ({}))
      pluginCtx.llm.registerModelDiscovery('llm-pi-ai', (request, signal) =>
        discoverModels({ ...request, signal }, request.provider ? stored : undefined))
    },
  })
  await scope
  t.after(() => ctx.fiber.dispose())
  const peer = { id: 'draft-owner', ctx, principal: { kind: 'owner' }, signal: new AbortController().signal, interactions: 'none', dispose: async () => {} }
  const invoke = (request, settingsNs = 'llm-pi-ai') => gateway.invoke({
    namespace: 'llm', method: 'discoverModelsWithHeaders', args: { settingsNs, request }, peer,
  })
  for (const api of APIS) {
    const initialKeyReads = keyReads
    const request = { baseURL: `${origin}/draft/v1`, api, apiKey: 'synthetic-typed-key', headers: [{ name: 'uSeR-aGeNt', value: 'draft/2' }] }
    assert.equal((await invoke(request))[0].id, 'capture-model')
    assert.equal(requests.at(-1).userAgent, 'draft/2')
    assert.equal(requests.at(-1)[api === 'anthropic-messages' ? 'apiKey' : 'authorization'], api === 'anthropic-messages' ? 'synthetic-typed-key' : 'Bearer synthetic-typed-key')
    await invoke({ ...request, provider: 'custom-stored', headers: [{ name: 'User-Agent', value: '' }] })
    assert.equal(requests.at(-1).userAgent, '')
    assert.equal(keyReads, initialKeyReads, 'a typed key keeps the stored resolver lazy')
    const { apiKey: _typedKey, ...storedRequest } = request
    await invoke({ ...storedRequest, provider: 'custom-stored', headers: [] })
    assert.equal(requests.at(-1).userAgent, userAgent(), 'empty list clears the stored UA')
    assert.equal(requests.at(-1).marker, undefined)
    await llm.remoteDiscoverModels('llm-pi-ai', { provider: 'custom-stored', baseURL: request.baseURL, api }, peer.signal)
    assert.equal(requests.at(-1).userAgent, 'saved/1', 'omitted headers retain saved values')
  }
  const before = requests.length
  await assert.rejects(invoke({ baseURL: origin, headers: [{ name: 'User-Agent', value: 'bad\nsynthetic-secret' }] }), error => {
    assert.equal(error.code, 'gateway/input-invalid')
    assert.equal(error.message.includes('synthetic-secret'), false)
    return true
  })
  await assert.rejects(invoke({ baseURL: origin, headers: [] }, 'other-adapter'), error => error.code === 'llm/model-discovery-rejected')
  await invoke({ provider: 'openai', headers: [] })
  assert.equal(requests.length, before, 'catalog discovery needs no network or credential')
  const cancelled = new AbortController()
  cancelled.abort()
  await assert.rejects(gateway.invoke({ namespace: 'llm', method: 'discoverModelsWithHeaders',
    args: { settingsNs: 'llm-pi-ai', request: { baseURL: origin, headers: [] } }, peer: { ...peer, signal: cancelled.signal } }))
  await scope.dispose()
  await assert.rejects(invoke({ baseURL: origin, headers: [] }), error => error.code === 'gateway/definition-unavailable')
})

test('build overlay refuses changed or repeated upstream anchors', () => {
  assert.throws(() => overlaySource('changed upstream', 'adapter.ts'), /expected one attribution anchor/)
  const anchor = 'for (const [name, value] of Object.entries(attributionHeaders())) headers.set(name, value)'
  assert.throws(() => overlaySource(`${anchor}\n${anchor}`, 'discovery.ts'), /expected one attribution anchor/)
  assert.throws(() => overlaySource(anchor, 'discovery.ts'), /expected one discovery headers anchor/)
})
