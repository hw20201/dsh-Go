import { RemoteError, TypertRemoteService } from '@deepseek-ai/dsh-typert-protocol'
import { describeProviderUserAgent } from './headers.mjs'

const PACKAGE = '@dsh-go/provider-user-agent-host'

function strictCodec(typeSymbol, parse) {
  return { mode: 'strict', typeSymbol: `${PACKAGE}#${typeSymbol}`, create: () => ({ parse }) }
}

export const describeInvocation = {
  id: `${PACKAGE}#providerUserAgent/describe`,
  service: 'providerUserAgent',
  namespace: 'providerUserAgent',
  method: 'describe',
  invocation: { kind: 'direct' },
  parameters: [{
    name: 'provider', wire: 'provider', source: 'json', acceptsUndefined: true,
    codec: strictCodec('ProviderRoute', value => {
      if (typeof value !== 'string' || value.length === 0) {
        throw new TypeError('provider must be a non-empty route key')
      }
      return value
    }),
  }],
  result: strictCodec('ProviderUserAgentDescription', value => {
    if (value === null || typeof value !== 'object' || value.supported !== true
      || typeof value.effectiveUserAgent !== 'string'
      || (value.provider !== undefined && typeof value.provider !== 'string')
      || (value.configuredUserAgent !== undefined && typeof value.configuredUserAgent !== 'string')
      || Object.keys(value).some(key => !['supported', 'provider', 'effectiveUserAgent', 'configuredUserAgent'].includes(key))) {
      throw new TypeError('Invalid provider User-Agent description')
    }
    return value
  }),
}

export class ProviderUserAgentService extends TypertRemoteService {
  constructor(ctx, providers) {
    super(ctx, 'providerUserAgent')
    this.providers = providers
  }

  describe(provider) {
    try {
      return describeProviderUserAgent(this.providers, provider)
    } catch (error) {
      if (error?.code === 'provider-user-agent/provider-unavailable') {
        throw new RemoteError(error.code, error.message, {})
      }
      throw error
    }
  }
}

function discoveryRequest(value) {
  const fields = ['provider', 'baseURL', 'api', 'apiKey', 'headers']
  if (value === null || typeof value !== 'object' || Array.isArray(value)
    || Object.keys(value).some(key => !fields.includes(key))
    || fields.slice(0, -1).some(key => value[key] !== undefined && typeof value[key] !== 'string')
    || !Array.isArray(value.headers)) {
    throw new TypeError('Invalid header-aware model discovery request')
  }
  const headers = new Headers()
  const entries = []
  for (const row of value.headers) {
    if (row === null || typeof row !== 'object' || Array.isArray(row)
      || Object.keys(row).some(key => key !== 'name' && key !== 'value')
      || typeof row.name !== 'string' || typeof row.value !== 'string') {
      throw new TypeError('Invalid model discovery header row')
    }
    try {
      if (headers.has(row.name)) throw new TypeError('Duplicate header')
      headers.set(row.name, row.value)
    } catch {
      // Native Headers errors may include a secret header value.
      throw new TypeError('Invalid or duplicate model discovery header')
    }
    entries.push([row.name, row.value])
  }
  return { ...value, headers: Object.fromEntries(entries) }
}

export const discoveryInvocation = {
  id: `${PACKAGE}#llm/discoverModelsWithHeaders`,
  service: 'dshGoProviderDiscovery',
  namespace: 'llm',
  method: 'discoverModelsWithHeaders',
  invocation: { kind: 'direct' },
  parameters: [
    { name: 'settingsNs', wire: 'settingsNs', source: 'json', codec: strictCodec('DiscoveryNamespace', value => {
      if (typeof value !== 'string' || value.length === 0) throw new TypeError('Invalid discovery namespace')
      return value
    }) },
    { name: 'request', wire: 'request', source: 'json', codec: strictCodec('DiscoveryRequestWithHeaders', discoveryRequest) },
  ],
  cancellation: { parameter: 'signal' },
  result: strictCodec('DiscoveredModels', value => {
    if (!Array.isArray(value) || value.some(model => model === null || typeof model !== 'object' || typeof model.id !== 'string')) {
      throw new TypeError('Invalid discovered models')
    }
    return value
  }),
}

class ProviderDiscoveryService extends TypertRemoteService {
  constructor(ctx, settingsNs) {
    super(ctx, 'dshGoProviderDiscovery', { namespace: 'llm' })
    this.settingsNs = settingsNs
  }

  discoverModelsWithHeaders(settingsNs, request, signal) {
    if (settingsNs !== this.settingsNs) {
      throw new RemoteError('llm/model-discovery-rejected', 'Header-aware discovery is unavailable for this namespace', { settingsNs })
    }
    return this.ctx.llm.remoteDiscoverModels(settingsNs, request, signal)
  }
}

export function registerProviderUserAgent(ctx, providers) {
  // Public host registry: strict named arguments avoid SRC parameter-name inference.
  // Both the descriptor and Service are owned by this plugin's Cordis lifecycle.
  ctx.typert.register({
    package: PACKAGE,
    face: 'host',
    schemas: [],
    model: { services: [], events: [], objects: [] },
    invocations: [describeInvocation, discoveryInvocation],
  })
  new ProviderDiscoveryService(ctx, ctx.fiber.entry?.options.id ?? 'llm-pi-ai')
  return new ProviderUserAgentService(ctx, providers)
}
