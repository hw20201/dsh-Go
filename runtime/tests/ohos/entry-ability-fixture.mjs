import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const entryDirectory = fileURLToPath(new URL('../../../app/ohos/entry/src/main/ets/entryability/', import.meta.url));

// Runtime-channel tests strip ArkTS imports before executing lifecycle callbacks.
// Check those real imports first so a missing or renamed retained plugin cannot be
// hidden by the JavaScript stand-ins used by the lifecycle tests.
export function assertEntryAbilityImports(source) {
  const imports = [...source.matchAll(/^import\s+(.+?)\s+from\s+['"]([^'"]+)['"];?$/gm)];
  for (const [symbol, target] of [
    ['RuntimePlugin', '../runtime/RuntimePlugin'],
    ['RuntimeController', '../runtime/RuntimeController'],
    ['VoicePlugin', '../plugins/VoicePlugin'],
    ['StreamingAsrPlugin', '../plugins/StreamingAsrPlugin'],
    ['NativeMediaPlugin', '../plugins/NativeMediaPlugin'],
    ['loadNativeHost', '../runtime/NativeHost'],
  ]) {
    assert.ok(imports.some(([, names, path]) => path === target &&
      names.split(/[^A-Za-z0-9_]+/).includes(symbol)), `EntryAbility must import ${symbol} from ${target}`);
  }
  for (const [, , target] of imports) {
    if (!target.startsWith('.')) continue;
    // Flutter generates this registrar during its build; it has no checked-in input.
    if (target === '../plugins/GeneratedPluginRegistrant') continue;
    const path = resolve(entryDirectory, target);
    assert.ok(['.ets', '.ts', '/index.ets', '/index.ts'].some(suffix => existsSync(path + suffix)),
      `EntryAbility import does not resolve: ${target}`);
  }
  for (const plugin of ['RuntimePlugin', 'VoicePlugin', 'StreamingAsrPlugin', 'NativeMediaPlugin']) {
    assert.match(source, new RegExp(`new\\s+${plugin}\\s*\\(`), `${plugin} must remain registered`);
  }
  for (const [owner, callbacks] of [
    ['RuntimeController', ['onForeground', 'onBackground', 'onDestroy']],
    ['VoicePlugin', ['onForeground', 'onBackground']],
    ['StreamingAsrPlugin', ['onForeground', 'onBackground']],
  ]) {
    for (const callback of callbacks) {
      assert.ok(source.includes(`${owner}.${callback}(this)`), `${owner}.${callback} must remain wired`);
    }
  }
  assert.ok(!imports.some(([, , path]) => /\/phone\//.test(path) ||
    /\/(?:SpeechPlugin|CompanionVoicePlugin|CompanionWidgetPlugin)$/.test(path)),
  'Retired phone, call and companion plugins must not be registered');
}
