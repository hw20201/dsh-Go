import { attributionHeaders } from '@deepseek-ai/dsh-llm'

/** Read only UA: never copy authorization, cookies, or any other route header into RPC data. */
function configuredUserAgent(configured) {
  let selected
  for (const [name, value] of Object.entries(configured ?? {})) {
    if (name.toLowerCase() === 'user-agent') selected = value
  }
  if (selected === undefined) return undefined
  try {
    // Use exactly Fetch's normalization, also used by the real outgoing request.
    return new Headers({ 'user-agent': selected }).get('user-agent')
  } catch {
    // Fetch's TypeError may include the rejected value. UA can itself be private.
    throw new TypeError('Invalid provider User-Agent header')
  }
}

/** One policy for inference, model discovery, and the capability query. */
export function applyProviderAttribution(headers, configured) {
  for (const [name, value] of Object.entries(attributionHeaders())) headers.set(name, value)
  const configuredValue = configuredUserAgent(configured)
  if (configuredValue !== undefined) headers.set('user-agent', configuredValue)
  return headers
}

/** No network or credential lookup; the getter reads the live provider settings. */
export function describeProviderUserAgent(providers, provider) {
  let configured
  if (provider !== undefined) {
    const routes = providers()
    if (!Object.hasOwn(routes, provider)) {
      const error = new Error('Provider is not owned by the pi-ai adapter')
      error.code = 'provider-user-agent/provider-unavailable'
      throw error
    }
    configured = routes[provider].headers
  }
  const headers = applyProviderAttribution(new Headers(), configured)
  const configuredValue = configuredUserAgent(configured)
  return {
    supported: true,
    ...(provider === undefined ? {} : { provider }),
    effectiveUserAgent: headers.get('user-agent'),
    ...(configuredValue === undefined ? {} : { configuredUserAgent: configuredValue }),
  }
}
