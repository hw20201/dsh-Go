// Runs the installed source's permission module only against synthetic services.
// It never boots a host, reads state.json, resolves credentials, or runs an agent.
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import test from 'node:test'

const root = process.env.DS_BOT_SOURCE_ROOT
assert.ok(root, 'Set DS_BOT_SOURCE_ROOT to the read-only ds-bot 0.4.7 source package')
const pkg = JSON.parse(await readFile(resolve(root, 'package.json'), 'utf8'))
assert.equal(pkg.name, 'ds-bot')
assert.equal(pkg.version, '0.4.7', 'Recheck source contracts before testing a different host release')
const { install } = await import(pathToFileURL(resolve(root, 'src/host/permissions.js')))

function fixture() {
  const options = ['read-only', 'workspace-write', 'danger-full-access', 'auto'].map(value => ({ value, name: value }))
  const bots = [
    { id: 'b1', name: 'One', permission: 'workspace-write', tasks: [
      { id: 't1', sessionId: 'dm-task-part', status: 'running' },
      { id: 't2', sessionId: 'group-task-part', roomId: 'r1', status: 'running' },
    ] },
    { id: 'b2', name: 'Two', permission: 'read-only' },
  ]
  const rooms = [
    { id: 'r1', name: 'Inherited', members: ['b1', 'b2'], sessions: { b1: 'r1-b1-part', b2: 'r1-b2-part' } },
    { id: 'r2', name: 'Override', members: ['b1'], permission: 'read-only', sessions: { b1: 'r2-b1-part' } },
  ]
  const agents = new Map()
  const changed = []
  const restarted = []
  let failOnce
  const service = {
    catalog: () => ({ options, defaultPreset: 'workspace-write' }),
    resolve: value => {
      if (!options.some(option => option.value === value)) throw new Error('Unknown permission')
      return value
    },
    set: (session, value) => {
      if (failOnce === session.id) { failOnce = undefined; throw new Error('Synthetic apply failure') }
      session.permission = value
      changed.push([session.id, value])
    },
  }
  const rt = {
    ctx: { get: name => name === 'permissionPresets' ? service : undefined, on: () => {} },
    state: { approvalPolicies: {} },
    groupOwners: new Map(rooms.flatMap(room => Object.entries(room.sessions).map(([botId, sessionId]) => [sessionId, { roomId: room.id, botId }]))),
    taskOwners: new Map([['group-task-part', { roomId: 'r1', botId: 'b1' }]]),
    botOf: id => bots.find(bot => bot.id === id),
    roomOf: id => rooms.find(room => room.id === id),
    chatOf: id => `${id}-dm-part`,
    groupSessionsOf: id => rooms.map(room => room.sessions[id]).filter(Boolean),
    resolveAgent: async id => {
      if (!agents.has(id)) agents.set(id, { session: { id, permission: 'workspace-write' } })
      return agents.get(id)
    },
    closeLocalAgentSession: async id => { restarted.push(id) },
    warn: () => {},
  }
  install(rt)
  return { rt, bots, rooms, agents, changed, restarted, failNext: id => { failOnce = id } }
}

test('persistent catalog excludes session-only auto review', () => {
  const { rt } = fixture()
  assert.deepEqual(rt.permissionCatalog().options.map(option => option.value), ['read-only', 'workspace-write', 'danger-full-access'])
})

test('Bot preset reaches actual own/task and inherited group sessions', async () => {
  const { rt, bots, changed } = fixture()
  await rt.setPermission(bots[0], 'danger-full-access')
  assert.equal(bots[0].permission, 'danger-full-access')
  assert.deepEqual(new Set(changed.map(([id]) => id)), new Set(['b1-dm-part', 'dm-task-part', 'r1-b1-part', 'group-task-part']))
  assert.ok(changed.every(([, value]) => value === 'danger-full-access'))
})

test('room override, future parts and explicit null inheritance leave private chats alone', async () => {
  const { rt, bots, rooms, agents, changed } = fixture()
  bots[0].permission = 'danger-full-access'
  await rt.setRoomPermission(rooms[0], 'workspace-write')
  assert.deepEqual(new Set(changed.map(([id]) => id)), new Set(['r1-b1-part', 'r1-b2-part', 'group-task-part']))
  await rt.applyPermission(bots[0], 'new-group-part', rooms[0])
  assert.equal(agents.get('new-group-part').session.permission, 'workspace-write')
  await rt.setRoomPermission(rooms[0], null)
  assert.equal(rooms[0].permission, undefined)
  assert.equal(agents.get('r1-b1-part').session.permission, 'danger-full-access')
  assert.equal(agents.get('r1-b2-part').session.permission, 'read-only')
  assert.ok(!changed.some(([id]) => id === 'b1-dm-part' || id === 'b2-dm-part'))
})

test('invalid preset and session-only auto are refused without writes', async () => {
  const { rt, bots, changed } = fixture()
  await assert.rejects(rt.setPermission(bots[0], 'not-a-preset'), /Unknown permission/)
  await assert.rejects(rt.setPermission(bots[0], 'auto'), /one Session only/)
  assert.equal(bots[0].permission, 'workspace-write')
  assert.deepEqual(changed, [])
})

test('failure while applying own sessions rolls the persisted Bot permission back', async () => {
  const { rt, bots, agents, failNext } = fixture()
  failNext('dm-task-part')
  await assert.rejects(rt.setPermission(bots[0], 'danger-full-access'), /Synthetic apply failure/)
  assert.equal(bots[0].permission, 'workspace-write')
  assert.equal(agents.get('b1-dm-part').session.permission, 'workspace-write')
  assert.equal(agents.get('dm-task-part').session.permission, 'workspace-write')
})
