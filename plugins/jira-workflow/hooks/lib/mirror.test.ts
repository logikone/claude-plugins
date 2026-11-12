import { expect, test } from 'claude-code/testing'
import { fakeCtx, fakeProcess } from './fake-ctx'
import { ConnectorError } from './jira'
import {
  DESCRIPTION_CAP,
  mirrorDir,
  packShards,
  readMirror,
  SCHEMA,
  SHARD_BYTES,
  toRecord,
  writeMirror,
} from './mirror'
import type { MirrorRecord } from './mirror'
import { envOf, memoryFs, rmAnswer } from './memory-world'

const node = (key: string, fields: Record<string, unknown> = {}) => ({
  key,
  fields: {
    summary: `Summary of ${key}`,
    status: { name: 'In Progress', statusCategory: { key: 'indeterminate', name: 'In Progress' } },
    issuetype: { name: 'Story', hierarchyLevel: 0 },
    resolution: null,
    resolutiondate: null,
    labels: ['a'],
    parent: { key: 'DEMO-4' },
    description: 'text',
    created: '2026-01-02T03:04:05.000+0000',
    updated: '2026-02-03T04:05:06.000+0000',
    ...fields,
  },
})
const levels = new Map([['Story', 0], ['Epic', 1]])
const record = (n: number, description = 'text'): MirrorRecord => ({
  key: `DEMO-${n}`,
  project: 'DEMO',
  type: 'Story',
  level: 0,
  status: 'To Do',
  category: 'new',
  resolution: null,
  resolved: null,
  summary: `Summary ${n}`,
  description,
  truncated: false,
  labels: [],
  parent: null,
  created: null,
  updated: null,
})

// --- toRecord ------------------------------------------------------------------------

test('toRecord maps every field of a search node', () => {
  const done = toRecord(
    node('DEMO-12', {
      status: { name: 'Done', statusCategory: { key: 'done' } },
      resolution: { name: 'Fixed' },
      resolutiondate: '2026-03-04T00:00:00.000+0000',
      labels: ['a', 'b'],
    }),
    'DEMO',
    levels,
  )

  expect(done).toEqual({
    key: 'DEMO-12',
    project: 'DEMO',
    type: 'Story',
    level: 0,
    status: 'Done',
    category: 'done',
    resolution: 'Fixed',
    resolved: '2026-03-04T00:00:00.000+0000',
    summary: 'Summary of DEMO-12',
    description: 'text',
    truncated: false,
    labels: ['a', 'b'],
    parent: 'DEMO-4',
    created: '2026-01-02T03:04:05.000+0000',
    updated: '2026-02-03T04:05:06.000+0000',
  })
})

test('toRecord reads a null description as an empty string and an ADF description as text', () => {
  expect(toRecord(node('DEMO-1', { description: null }), 'DEMO', levels).description).toBe('')

  const adf = { type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text: 'Purpose' }] }] }
  expect(toRecord(node('DEMO-1', { description: adf }), 'DEMO', levels).description).toBe('Purpose\n')
})

test('toRecord cuts a description over the cap, sets truncated, and never splits a surrogate pair', () => {
  const long = toRecord(node('DEMO-1', { description: 'x'.repeat(DESCRIPTION_CAP + 50) }), 'DEMO', levels)
  expect(long.description.length).toBe(DESCRIPTION_CAP)
  expect(long.truncated).toBe(true)

  const exact = toRecord(node('DEMO-1', { description: 'x'.repeat(DESCRIPTION_CAP) }), 'DEMO', levels)
  expect(exact.truncated).toBe(false)

  const pair = toRecord(node('DEMO-1', { description: `${'x'.repeat(DESCRIPTION_CAP - 1)}😀tail` }), 'DEMO', levels)
  expect(pair.description).toBe('x'.repeat(DESCRIPTION_CAP - 1))
  expect(pair.truncated).toBe(true)
})

test('toRecord falls back to the cached level when the node has none, and throws when no level is known', () => {
  const noLevel = node('DEMO-2', { issuetype: { name: 'Epic' } })
  expect(toRecord(noLevel, 'DEMO', levels).level).toBe(1)

  const unknown = node('DEMO-3', { issuetype: { name: 'Initiative' } })
  expect(() => toRecord(unknown, 'DEMO', levels)).toThrow(ConnectorError)
})

test('toRecord reads the category from the key, then the category name, then a status named Done', () => {
  const cat = (status: unknown) => toRecord(node('DEMO-1', { status }), 'DEMO', levels).category

  expect(cat({ name: 'Weird', statusCategory: { key: 'NEW' } })).toBe('new')
  expect(cat({ name: 'Weird', statusCategory: { name: 'In Progress' } })).toBe('indeterminate')
  expect(cat({ name: 'Weird', statusCategory: { name: 'To Do' } })).toBe('new')
  expect(cat({ name: 'Done' })).toBe('done')
  expect(cat({ name: 'Weird' })).toBe(null)
})

test('toRecord throws for a node with no key', () => {
  expect(() => toRecord({ fields: {} }, 'DEMO', levels)).toThrow(ConnectorError)
})

// --- packShards ----------------------------------------------------------------------

const bytes = (text: string) => new TextEncoder().encode(text).length

test('packShards holds every record once, in key-number order, and keeps each shard under SHARD_BYTES in UTF-8', () => {
  const wide = '日本語'.repeat(110) // 330 characters, 990 bytes
  const records = Array.from({ length: 3000 }, (_, i) => record(3000 - i, wide))

  const shards = packShards(records)

  expect(shards.length).toBeGreaterThan(2)
  expect(shards.every(s => bytes(s) <= SHARD_BYTES)).toBe(true)
  const keys = shards.flatMap(s => s.split('\n').filter(l => l !== '')).map(l => (JSON.parse(l) as MirrorRecord).key)
  expect(keys).toEqual(Array.from({ length: 3000 }, (_, i) => `DEMO-${i + 1}`))
})

test('packShards of no record is no shard', () => {
  expect(packShards([])).toEqual([])
})

// --- mirrorDir -----------------------------------------------------------------------

test('mirrorDir uses CLAUDE_CONFIG_DIR when it is set, and HOME plus /.claude when it is not', async () => {
  const set = fakeCtx({ env: envOf({ CLAUDE_CONFIG_DIR: '/cfg', HOME: '/home/a' }) })
  const unset = fakeCtx({ env: envOf({ HOME: '/home/a' }) })
  const empty = fakeCtx({ env: envOf({ CLAUDE_CONFIG_DIR: '', HOME: '/home/a' }) })

  expect(await mirrorDir(set, 'cloud-1', 'DEMO')).toBe('/cfg/jira-workflow/mirror/cloud-1/DEMO')
  expect(await mirrorDir(unset, 'cloud-1', 'DEMO')).toBe('/home/a/.claude/jira-workflow/mirror/cloud-1/DEMO')
  expect(await mirrorDir(empty, 'cloud-1', 'DEMO')).toBe('/home/a/.claude/jira-workflow/mirror/cloud-1/DEMO')
})

test('mirrorDir throws when neither variable is set', async () => {
  await expect(mirrorDir(fakeCtx({ env: envOf({}) }), 'c', 'DEMO')).rejects.toThrow(
    'cannot find the Claude config directory: HOME and CLAUDE_CONFIG_DIR are unset',
  )
})

test('mirrorDir turns a cloud ID that is a site URL into one safe path segment', async () => {
  const ctx = fakeCtx({ env: envOf({ HOME: '/h' }) })

  const dir = await mirrorDir(ctx, 'https://acme.atlassian.net/', 'DEMO')

  expect(dir).toBe('/h/.claude/jira-workflow/mirror/https___acme.atlassian.net_/DEMO')
})

// --- writeMirror and readMirror ------------------------------------------------------

const world = (opts: { failWrite?: (path: string) => boolean } = {}) => {
  const files: Record<string, string> = {}
  const log: string[] = []
  const { process, calls } = fakeProcess(rmAnswer(files))
  const ctx = fakeCtx({ env: envOf({ HOME: '/h' }), fs: memoryFs(files, { ...opts, log }), process })
  return { ctx, files, log, rm: calls }
}
const ROOT = '/h/.claude/jira-workflow/mirror'
const DIR = `${ROOT}/c1/DEMO`
const meta = (now: number) => ({ now, watermark: '2026-02-03T04:05:06.000+0000', mode: 'full' as const, fetched: 3 })
const shardFiles = (files: Record<string, string>) => Object.keys(files).filter(p => p.endsWith('.jsonl')).sort()

test('a mirror round-trips: records, meta, and the files under the cloud ID and the project', async () => {
  const { ctx, files } = world()
  const records = [record(2), record(1, 'Épée')]

  const written = await writeMirror(ctx, 'c1', 'DEMO', records, meta(1_700_000_000_000))
  const read = await readMirror(ctx, 'c1', 'DEMO')

  expect(written).toEqual({
    schema: SCHEMA,
    project: 'DEMO',
    generation: '1700000000000',
    syncedAt: '2023-11-14T22:13:20.000Z',
    watermark: '2026-02-03T04:05:06.000+0000',
    count: 2,
    shards: ['g1700000000000-0.jsonl'],
    mode: 'full',
    fetched: 3,
  })
  expect(read!.meta).toEqual(written)
  expect(read!.records).toEqual([record(1, 'Épée'), record(2)])
  expect(Object.keys(files).sort()).toEqual([`${ROOT}/.gitignore`, `${DIR}/g1700000000000-0.jsonl`, `${DIR}/meta.json`])
})

test('the mirror root gets a .gitignore that holds *, written before the first shard, so a config directory that is a repo never stages the mirror', async () => {
  const { ctx, files, log } = world()

  await writeMirror(ctx, 'c1', 'DEMO', [record(1)], meta(100))

  expect(files[`${ROOT}/.gitignore`]).toBe('*\n')
  expect(log[0]).toBe(`${ROOT}/.gitignore`)
})

test('a .gitignore that the mirror root already holds is left as it is, and a second project does not rewrite it', async () => {
  const { ctx, files, log } = world()
  files[`${ROOT}/.gitignore`] = '# a person edited this\n*\n!keep\n'

  await writeMirror(ctx, 'c1', 'DEMO', [record(1)], meta(100))
  await writeMirror(ctx, 'c1', 'OPS', [record(1)], meta(100))

  expect(files[`${ROOT}/.gitignore`]).toBe('# a person edited this\n*\n!keep\n')
  expect(log.filter(p => p.endsWith('.gitignore'))).toEqual([])
})

test('a mirror of zero records round-trips', async () => {
  const { ctx } = world()

  await writeMirror(ctx, 'c1', 'DEMO', [], meta(5))
  const read = await readMirror(ctx, 'c1', 'DEMO')

  expect(read!.records).toEqual([])
  expect(read!.meta.count).toBe(0)
  expect(read!.meta.shards).toEqual([])
})

test('meta.json is written after every shard', async () => {
  const { ctx, log } = world()
  const wide = 'x'.repeat(3000)

  await writeMirror(ctx, 'c1', 'DEMO', Array.from({ length: 1000 }, (_, i) => record(i + 1, wide)), meta(10))

  expect(log.filter(p => p.endsWith('.jsonl')).length).toBeGreaterThan(2)
  expect(log[log.length - 1]).toBe(`${DIR}/meta.json`)
})

test('a sync keeps the previous generation and removes the ones before it', async () => {
  const { ctx, files, rm } = world()

  await writeMirror(ctx, 'c1', 'DEMO', [record(1)], meta(100))
  await writeMirror(ctx, 'c1', 'DEMO', [record(1)], meta(200))
  expect(shardFiles(files)).toEqual([`${DIR}/g100-0.jsonl`, `${DIR}/g200-0.jsonl`])

  await writeMirror(ctx, 'c1', 'DEMO', [record(1)], meta(300))
  expect(shardFiles(files)).toEqual([`${DIR}/g200-0.jsonl`, `${DIR}/g300-0.jsonl`])
  expect(rm).toEqual([['rm', '-f', `${DIR}/g100-0.jsonl`]])
})

test('a sync keeps a shard of a newer generation that no meta names yet, and removes an orphan older than the previous generation', async () => {
  const { ctx, files } = world()
  await writeMirror(ctx, 'c1', 'DEMO', [record(1)], meta(100))
  files[`${DIR}/g500-0.jsonl`] = 'another session wrote this and has not published it\n'
  files[`${DIR}/g50-0.jsonl`] = 'an orphan of a crashed sync\n'

  await writeMirror(ctx, 'c1', 'DEMO', [record(1)], meta(300))

  expect(shardFiles(files)).toEqual([`${DIR}/g100-0.jsonl`, `${DIR}/g300-0.jsonl`, `${DIR}/g500-0.jsonl`])
})

test('a meta.json write that fails leaves the old mirror readable', async () => {
  const state = world()
  await writeMirror(state.ctx, 'c1', 'DEMO', [record(1)], meta(100))
  const failing = world({ failWrite: p => p.endsWith('meta.json') })
  Object.assign(failing.files, state.files)

  await expect(writeMirror(failing.ctx, 'c1', 'DEMO', [record(1), record(2)], meta(200))).rejects.toThrow('EIO')
  const read = await readMirror(failing.ctx, 'c1', 'DEMO')

  expect(read!.records).toEqual([record(1)])
  expect(read!.meta.generation).toBe('100')
})

test('readMirror returns undefined when there is no meta.json, and when the schema differs', async () => {
  const { ctx, files } = world()
  expect(await readMirror(ctx, 'c1', 'DEMO')).toBeUndefined()

  files[`${DIR}/meta.json`] = JSON.stringify({ schema: SCHEMA + 1, anything: 'else' })
  expect(await readMirror(ctx, 'c1', 'DEMO')).toBeUndefined()
})

test('readMirror throws for a meta that does not parse, a missing shard, a shard that does not parse, and a count mismatch', async () => {
  const { ctx, files } = world()
  await writeMirror(ctx, 'c1', 'DEMO', [record(1), record(2)], meta(100))
  const shard = `${DIR}/g100-0.jsonl`
  const good = { meta: files[`${DIR}/meta.json`]!, shard: files[shard]! }

  files[`${DIR}/meta.json`] = '{not json'
  await expect(readMirror(ctx, 'c1', 'DEMO')).rejects.toThrow()

  files[`${DIR}/meta.json`] = good.meta
  delete files[shard]
  await expect(readMirror(ctx, 'c1', 'DEMO')).rejects.toThrow('g100-0.jsonl')

  files[shard] = '{"key":"DEMO-1"}\nnot json\n'
  await expect(readMirror(ctx, 'c1', 'DEMO')).rejects.toThrow()

  files[shard] = good.shard.split('\n')[0]! + '\n'
  await expect(readMirror(ctx, 'c1', 'DEMO')).rejects.toThrow('2')
})
