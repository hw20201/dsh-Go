import { readFile } from 'node:fs/promises'
import { createRequire, isBuiltin } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

export const DSH_VERSION = '0.2.2-rc.5'
export const PI_AI_VERSION = '1.7.0'
const project = dirname(fileURLToPath(import.meta.url))
const requireHere = createRequire(import.meta.url)
const attributionLine = 'for (const [name, value] of Object.entries(attributionHeaders())) headers.set(name, value)'

/** Fail on upstream drift instead of producing an unreviewed adapter. */
export function overlaySource(source, file) {
  const argument = file === 'adapter.ts' ? 'configured' : file === 'discovery.ts' ? 'configuredHeaders' : undefined
  if (argument === undefined) throw new Error('Unexpected pi-ai overlay source')
  if (source.split(attributionLine).length !== 2) {
    throw new Error(`Unsupported pi-ai source: expected one attribution anchor in ${file}`)
  }
  if (file === 'discovery.ts') {
    const headerLine = 'const headers = new Headers(stored?.headers === undefined ? undefined : Object.entries(stored.headers))'
    if (source.split(headerLine).length !== 2) {
      throw new Error('Unsupported pi-ai source: expected one discovery headers anchor')
    }
    source = source.replace(headerLine,
      'const configuredHeaders = request.headers ?? stored?.headers\n    const headers = new Headers(configuredHeaders === undefined ? undefined : Object.entries(configuredHeaders))')
  }
  return "import { applyProviderAttribution } from '@dsh-go/provider-user-agent-policy'\n"
    + source.replace(attributionLine, `applyProviderAttribution(headers, ${argument})`)
}

export async function buildHostBundle({ host, testing = false } = {}) {
  const hostDirectory = resolve(host ?? process.env.DSH_INSTALL_DIR ?? (() => {
    try { return dirname(requireHere.resolve('@deepseek-ai/dsh/package.json')) }
    catch { throw new Error('Pass --host <DSH installation directory> or set DSH_INSTALL_DIR') }
  })())
  const hostRequire = createRequire(join(hostDirectory, 'package.json'))
  const manifest = async path => JSON.parse(await readFile(path, 'utf8'))
  const installed = await manifest(join(hostDirectory, 'package.json'))
  const upstreamManifestPath = hostRequire.resolve('@deepseek-ai/dsh-llm-pi-ai/package.json')
  const upstream = await manifest(upstreamManifestPath)
  const upstreamRoot = dirname(upstreamManifestPath)
  let pi
  for (const directory of createRequire(upstreamManifestPath).resolve.paths('@earendil-works/pi-ai') ?? []) {
    try {
      pi = await manifest(join(directory, '@earendil-works/pi-ai/package.json'))
      break
    } catch (error) {
      if (error.code !== 'ENOENT') throw error
    }
  }
  if (installed.name !== '@deepseek-ai/dsh' || installed.version !== DSH_VERSION
    || upstream.version !== DSH_VERSION || pi?.version !== PI_AI_VERSION) {
    throw new Error(`Unsupported host versions: require DSH and llm-pi-ai ${DSH_VERSION}, pi-ai ${PI_AI_VERSION}`)
  }
  const policy = join(project, 'src/headers.mjs')
  const overlayFiles = new Map(['adapter.ts', 'discovery.ts'].map(name => [join(upstreamRoot, 'src', name), name]))
  const changed = new Set()
  const { build } = await import('esbuild')
  await build({
    absWorkingDir: project,
    entryPoints: [testing ? 'test/harness.mjs' : 'src/index.mjs'],
    outfile: testing ? '.test/host.mjs' : 'lib/index.mjs',
    platform: 'node', target: 'node24', format: 'esm', bundle: true, packages: testing ? 'bundle' : 'external',
    legalComments: 'inline',
    banner: { js: '// Includes MIT-licensed DSH pi-ai source, copyright (c) 2026 DeepSeek. See THIRD_PARTY_NOTICES.md.' },
    plugins: [{
      name: 'reviewed-pi-ai-user-agent-policy',
      setup(esbuild) {
        esbuild.onResolve({ filter: /^@dsh-go\/pi-ai-upstream\// }, args => {
          const name = args.path.slice('@dsh-go/pi-ai-upstream/'.length)
          if (!['index', 'adapter', 'config', 'discovery'].includes(name)) {
            throw new Error('Unexpected pi-ai source entry')
          }
          return { path: hostRequire.resolve(`@deepseek-ai/dsh-llm-pi-ai/src/${name}.ts`) }
        })
        esbuild.onResolve({ filter: /^@dsh-go\/provider-user-agent-policy$/ }, () => ({ path: policy }))
        esbuild.onLoad({ filter: /[\\/](adapter|discovery)\.ts$/ }, async args => {
          const name = overlayFiles.get(args.path)
          if (name === undefined) return
          const source = await readFile(args.path, 'utf8')
          changed.add(name)
          return { contents: overlaySource(source, name), loader: 'ts', resolveDir: dirname(args.path) }
        })
        if (testing) {
          // Test artifact resolves peers against the selected host, without touching
          // its package tree. Production output keeps normal package peer imports.
          esbuild.onResolve({ filter: /^[^./]/ }, async args => {
            if (args.pluginData === 'host-peer') return
            if (isBuiltin(args.path)) return { path: args.path, external: true }
            const resolved = await esbuild.resolve(args.path, {
              resolveDir: hostDirectory, kind: 'import-statement', pluginData: 'host-peer',
            })
            if (resolved.errors.length > 0) return { errors: resolved.errors }
            return { path: resolved.path, external: true }
          })
        }
      },
    }],
  })
  if (changed.size !== 2) throw new Error('Build did not traverse both reviewed pi-ai source files')
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2)
  let host
  let testing = false
  for (let index = 0; index < args.length; index += 1) {
    if (args[index] === '--test') testing = true
    else if (args[index] === '--host' && args[index + 1]) host = args[++index]
    else throw new Error('Usage: node build.mjs [--host <DSH installation directory>] [--test]')
  }
  await buildHostBundle({ host, testing })
}
