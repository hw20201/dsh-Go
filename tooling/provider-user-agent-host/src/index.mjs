import { APP_IDENTITY } from '@deepseek-ai/dsh-llm'
import {
  Config, name, inject as originalInject, apply as originalApply,
} from '@dsh-go/pi-ai-upstream/index'
import { registerProviderUserAgent } from './service.mjs'

export { Config, name }
export const inject = [...originalInject, 'typert']

export function apply(ctx, config) {
  if (APP_IDENTITY.version !== '0.2.2-rc.5') {
    throw new Error('provider-user-agent-host requires DSH 0.2.2-rc.5; rebuild against a reviewed version before upgrading')
  }
  // Preserve upstream settings, credentials, OAuth, adapter, discovery, and lifecycle glue.
  originalApply(ctx, config)
  registerProviderUserAgent(ctx, () => config.providers.get() ?? {})
}
