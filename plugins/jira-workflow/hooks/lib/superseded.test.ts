import { expect, test } from 'claude-code/testing'
import { newNet } from './jira'
import { NOW, world } from './jira-world'
import { writeMirror } from './mirror'
import type { MirrorRecord } from './mirror'
import { findSuperseded, MAX_OLD, supersededScanTool } from './superseded'

const DAY = 86_400_000
const HOUR = 3_600_000
const net = () => newNet(10_000, { retries: 0 })
const ago = (days: number) => new Date(NOW - days * DAY).toISOString()

const rec = (key: string, summary: string, o: Partial<MirrorRecord> = {}): MirrorRecord => ({
  key,
  project: key.slice(0, key.lastIndexOf('-')),
  type: 'Story',
  level: 0,
  status: 'To Do',
  category: 'new',
  resolution: null,
  resolved: null,
  summary,
  description: '',
  truncated: false,
  labels: [],
  parent: null,
  created: ago(400),
  updated: ago(300),
  ...o,
})
const base = { project: 'DEMO', now: NOW, afterDays: 180, threshold: 0.3, limit: 20 }
const pairsOf = (...args: Parameters<typeof findSuperseded>) => findSuperseded(...args).pairs
const oldOne = rec('DEMO-1', 'frobnicate the payment widget', { created: ago(400), updated: ago(300) })
const newer = (key: string, summary: string, o: Partial<MirrorRecord> = {}) =>
  rec(key, summary, { created: ago(30), updated: ago(2), ...o })

// --- findSuperseded ------------------------------------------------------------------

test('an old open issue pairs with a newer issue that shares its text', () => {
  const pairs = pairsOf([oldOne, newer('DEMO-2', 'frobnicate payment widgets')], base)

  expect(pairs.length).toBe(1)
  expect(pairs[0]).toMatchObject({ old: 'DEMO-1', newer: 'DEMO-2' })
  expect(pairs[0]!.similarity).toBeGreaterThan(0.3)
  expect(pairs[0]!.matched).toContain('frobnicate')
})

test('an issue updated within the age is not old, and a done issue is not old', () => {
  const recent = rec('DEMO-1', 'frobnicate the payment widget', { created: ago(400), updated: ago(10) })
  const finished = rec('DEMO-1', 'frobnicate the payment widget', { status: 'Done', category: 'done' })
  const twin = newer('DEMO-2', 'frobnicate payment widgets')

  expect(pairsOf([recent, twin], base)).toEqual([])
  expect(pairsOf([finished, twin], base)).toEqual([])
})

test('an issue with no usable timestamp is never old', () => {
  const undated = rec('DEMO-1', 'frobnicate the payment widget', { created: null, updated: null })

  expect(pairsOf([undated, newer('DEMO-2', 'frobnicate payment widgets')], base)).toEqual([])
})

test('a newer issue that was created before the old issue is not a match', () => {
  const earlier = rec('DEMO-2', 'frobnicate payment widgets', { created: ago(500), updated: ago(2) })

  expect(pairsOf([oldOne, earlier], base)).toEqual([])
})

test('the threshold is exact: a pair at the threshold stays, and one just above it goes', () => {
  const records = [oldOne, newer('DEMO-2', 'frobnicate payment widgets and more')]
  const at = pairsOf(records, { ...base, threshold: 0 })[0]!.similarity

  expect(pairsOf(records, { ...base, threshold: at }).length).toBe(1)
  expect(pairsOf(records, { ...base, threshold: at + 1e-9 })).toEqual([])
})

test('an old issue keeps its one best newer issue, and a done newer issue counts', () => {
  const weak = newer('DEMO-2', 'payment widget')
  const strong = newer('DEMO-3', 'frobnicate the payment widget', { status: 'Done', category: 'done', resolved: ago(5) })

  const pairs = pairsOf([oldOne, weak, strong], base)

  expect(pairs.map(p => [p.old, p.newer])).toEqual([['DEMO-1', 'DEMO-3']])
})

test('pairs sort by similarity, then by the old key, and limit cuts the list', () => {
  const a = rec('DEMO-1', 'frobnicate the payment widget')
  const b = rec('DEMO-2', 'frobnicate the payment widget')
  const c = rec('DEMO-3', 'ledger export job')
  const records = [a, b, c, newer('DEMO-10', 'frobnicate the payment widget'), newer('DEMO-11', 'ledger export job')]

  const all = pairsOf(records, { ...base, threshold: 0.2 })

  expect(all.map(p => p.old)).toEqual(expect.arrayContaining(['DEMO-1', 'DEMO-2', 'DEMO-3']))
  const tied = all.filter(p => p.similarity === all[0]!.similarity).map(p => p.old)
  expect(tied).toEqual([...tied].sort())
  expect(pairsOf(records, { ...base, threshold: 0.2, limit: 1 }).length).toBe(1)
})

test('an old container does not pair with its own newer child, and an old child does not pair with its newer parent', () => {
  const container = rec('DEMO-1', 'frobnicate the payment widget', { type: 'Epic', level: 1 })
  const child = newer('DEMO-2', 'frobnicate payment widgets', { parent: 'DEMO-1' })
  const oldChild = rec('DEMO-1', 'frobnicate the payment widget', { parent: 'DEMO-2' })
  const parent = newer('DEMO-2', 'frobnicate payment widgets', { type: 'Epic', level: 1 })

  expect(pairsOf([container, child], base)).toEqual([])
  expect(pairsOf([oldChild, parent], base)).toEqual([])
})

test('more than MAX_OLD old issues: the oldest MAX_OLD are scanned, and the result counts both numbers', () => {
  const olds = Array.from({ length: MAX_OLD + 5 }, (_, i) =>
    rec(`DEMO-${i + 1}`, `uniq${i + 1}x`, { created: ago(500), updated: ago(400 - (i + 1) * 0.1) }),
  )
  // The first old issue is among the oldest, so it is scanned. The last is among the newest of the old, so it is cut.
  const twins = [newer('DEMO-5001', 'uniq1x'), newer('DEMO-5002', `uniq${MAX_OLD + 5}x`)]

  const result = findSuperseded([...olds, ...twins], base)

  expect(MAX_OLD).toBe(1000)
  expect(result.scanned).toBe(MAX_OLD)
  expect(result.total).toBe(MAX_OLD + 5)
  expect(result.pairs.map(p => p.old)).toEqual(['DEMO-1'])
})

test('the same records give the same pairs twice', () => {
  const records = [oldOne, newer('DEMO-2', 'frobnicate payment widgets'), newer('DEMO-3', 'payment widget frobnicate')]

  expect(pairsOf(records, base)).toEqual(pairsOf(records, base))
})

test('only the named project has old issues, and a newer issue of another project still counts', () => {
  const foreignOld = rec('OPS-1', 'frobnicate the payment widget')
  const records = [oldOne, foreignOld, newer('OPS-2', 'frobnicate payment widgets')]

  const pairs = pairsOf(records, base)

  expect(pairs.map(p => [p.old, p.newer])).toEqual([['DEMO-1', 'OPS-2']])
})

test('a container does not match the old issue that it holds: ranking uses each record on its own text', () => {
  const heldOld = rec('DEMO-1', 'frobnicate the payment widget', { parent: 'DEMO-2' })
  const container = newer('DEMO-2', 'alpha epic', { type: 'Epic', level: 1 })

  expect(pairsOf([heldOld, container], base)).toEqual([])
})

// The 10 s hook budget counts the module's own code. The cap on old issues bounds the work, so the
// test below checks the work done. A wall-clock bound stays only as a backstop at the real budget.
function seeded(seed: number) {
  let s = seed
  return () => (s = (s * 1664525 + 1013904223) % 4294967296) / 4294967296
}

test('1,000 old issues in a corpus of 5,000 records are all ranked, inside the 10 s hook budget', () => {
  const next = seeded(5)
  const words = Array.from({ length: 2000 }, (_, i) => `w${i.toString(36)}x`)
  const text = (n: number) => Array.from({ length: n }, () => words[Math.floor(next() ** 2 * words.length)]!).join(' ')
  const records = Array.from({ length: 5000 }, (_, i) =>
    rec(`DEMO-${i + 1}`, text(8), {
      description: text(112),
      created: ago(i < 1000 ? 400 : 30),
      updated: ago(i < 1000 ? 300 : 2),
    }),
  )

  const started = Date.now()
  const result = findSuperseded(records, { ...base, threshold: 0.9 })
  const took = Date.now() - started

  expect(result.total).toBe(1000)
  expect(result.scanned).toBe(1000)
  // Backstop only: the hook budget is the contract, and a loaded runner stays far below it.
  expect(took).toBeLessThan(10_000)
})

// --- the tool ------------------------------------------------------------------------

const seededWorld = async (opts: Parameters<typeof world>[0], mirror: MirrorRecord[]) => {
  const w = world(opts)
  await writeMirror(w.ctx, 'c1', 'DEMO', mirror, { now: NOW - HOUR, watermark: null, mode: 'full', fetched: mirror.length })
  return w
}

test('the answer holds the header, the hints line, and each pair with both summaries', async () => {
  const w = await seededWorld({ settings: { superseded_threshold: 0.3 } }, [
    oldOne,
    newer('DEMO-2', 'frobnicate payment widgets', { status: 'Done', category: 'done', resolved: ago(5) }),
  ])

  const out = await supersededScanTool(w.ctx, { project: 'DEMO' }, net())

  const lines = out.split('\n')
  expect(lines[0]).toBe('Mirror DEMO: 2 issues, synced 2026-11-12T11:00:00.000Z, 1 h ago.')
  expect(lines[1]).toBe('Ranking is text similarity, not judgment.')
  expect(lines[2]).toBe('Hints only. Each pair shares text. A person decides whether one supersedes the other.')
  expect(lines[3]).toBe('1. DEMO-1 [To Do · updated 300 d ago] frobnicate the payment widget')
  expect(lines[4]).toMatch(/^ {3}-> DEMO-2 \[Done · created 30 d ago\] similarity \d\.\d\d \(matched: .+\)$/)
  expect(lines[5]).toBe('      frobnicate payment widgets')
})

test('a project with no old open issue gets one sentence after the header', async () => {
  const w = await seededWorld({}, [rec('DEMO-1', 'fresh work', { created: ago(5), updated: ago(1) })])

  const out = await supersededScanTool(w.ctx, { project: 'DEMO' }, net())

  expect(out.split('\n').pop()).toBe('No old open issue has a close newer match.')
  expect(out).not.toContain('Hints only')
})

test('a pair whose old issue has an updated that does not parse shows its creation, and never "undefined"', async () => {
  const w = await seededWorld({ settings: { superseded_threshold: 0.3 } }, [
    rec('DEMO-1', 'frobnicate the payment widget', { created: ago(400), updated: 'not a date' }),
    newer('DEMO-2', 'frobnicate payment widgets'),
  ])

  const out = await supersededScanTool(w.ctx, { project: 'DEMO' }, net())

  expect(out).toContain('1. DEMO-1 [To Do · created 400 d ago] frobnicate the payment widget')
  expect(out).not.toContain('undefined')
})

test('a scan that cut the old issues says how many it scanned, in the answer with pairs and in the answer with none', async () => {
  const olds = Array.from({ length: MAX_OLD + 1 }, (_, i) =>
    rec(`DEMO-${i + 1}`, `uniq${i + 1}x`, { created: ago(500), updated: ago(400 - (i + 1) * 0.1) }),
  )
  const none = await seededWorld({ settings: { superseded_threshold: 0.3 } }, olds)
  const some = await seededWorld({ settings: { superseded_threshold: 0.3 } }, [...olds, newer('DEMO-5001', 'uniq1x')])

  const noneOut = await supersededScanTool(none.ctx, { project: 'DEMO' }, net())
  const someOut = await supersededScanTool(some.ctx, { project: 'DEMO' }, net())

  expect(noneOut).toContain('Scanned the 1,000 oldest of 1,001 old issues.')
  expect(noneOut.split('\n').pop()).toBe('No scanned issue has a close newer match.')
  expect(someOut).toContain('Scanned the 1,000 oldest of 1,001 old issues.')
  expect(someOut).toContain('1. DEMO-1 ')
})

test('limit caps the pairs', async () => {
  const records = [
    rec('DEMO-1', 'frobnicate the payment widget'),
    rec('DEMO-2', 'ledger export job nightly'),
    newer('DEMO-10', 'frobnicate the payment widget'),
    newer('DEMO-11', 'ledger export job nightly'),
  ]
  const w = await seededWorld({ settings: { superseded_threshold: 0.3 } }, records)

  const out = await supersededScanTool(w.ctx, { project: 'DEMO', limit: 1 }, net())

  expect(out.match(/^\d+\. /gm)?.length).toBe(1)
})

test('a project that is unavailable, a project that is not in the repo, and a call with no project each throw', async () => {
  const down = world({ projects: ['DEMO', 'OPS'], fail: (_t, args) => JSON.stringify(args).includes('OPS') })
  await writeMirror(down.ctx, 'c1', 'DEMO', [rec('DEMO-1', 'a')], { now: NOW - HOUR, watermark: null, mode: 'full', fetched: 1 })
  const w = await seededWorld({}, [rec('DEMO-1', 'a')])

  await expect(supersededScanTool(down.ctx, { project: 'OPS' }, net())).rejects.toThrow('OPS')
  await expect(supersededScanTool(w.ctx, { project: 'ZZZ' }, net())).rejects.toThrow('jira_projects')
  await expect(supersededScanTool(w.ctx, {}, net())).rejects.toThrow('project')
})
