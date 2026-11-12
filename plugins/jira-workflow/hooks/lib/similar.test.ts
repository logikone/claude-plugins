import { expect, test } from 'claude-code/testing'
import { newNet } from './jira'
import { issue, NOW, OLD, world } from './jira-world'
import { writeMirror } from './mirror'
import type { MirrorRecord } from './mirror'
import { rankSimilar, similarIssuesTool } from './similar'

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
  created: null,
  updated: null,
  ...o,
})
const done = (key: string, summary: string, resolvedDaysAgo: number | null, o: Partial<MirrorRecord> = {}) =>
  rec(key, summary, {
    status: 'Done',
    category: 'done',
    resolved: resolvedDaysAgo === null ? null : ago(resolvedDaysAgo),
    ...o,
  })
const idsOf = (hits: { id: string }[]) => hits.map(h => h.id).sort()
const base = { now: NOW, limit: 20 }

// --- rankSimilar ---------------------------------------------------------------------

const records = [
  rec('DEMO-1', 'payment routing fails'),
  done('DEMO-2', 'payment page copy', 10),
  done('DEMO-3', 'payment bug report', 200),
  rec('OPS-1', 'payment outage'),
  done('DEMO-4', 'payment ledger', null),
]

test('the scope open keeps records that are not done', () => {
  expect(idsOf(rankSimilar(records, 'payment', { ...base, scope: 'open' }))).toEqual(['DEMO-1', 'OPS-1'])
})

test('the scope recent keeps open records and done records resolved in the last 90 days', () => {
  expect(idsOf(rankSimilar(records, 'payment', { ...base, scope: 'recent' }))).toEqual(['DEMO-1', 'DEMO-2', 'OPS-1'])
})

test('the scope all keeps every record', () => {
  expect(idsOf(rankSimilar(records, 'payment', { ...base, scope: 'all' }))).toEqual(['DEMO-1', 'DEMO-2', 'DEMO-3', 'DEMO-4', 'OPS-1'])
})

test('in the scope recent a done record resolved 89 days ago is in, one resolved 91 days ago is out, and one with no resolved is out', () => {
  const edge = [done('DEMO-1', 'payment', 89), done('DEMO-2', 'payment', 91), done('DEMO-3', 'payment', null)]

  expect(idsOf(rankSimilar(edge, 'payment', { ...base, scope: 'recent' }))).toEqual(['DEMO-1'])
})

test('the project filter keeps one project, and exclude leaves out one key', () => {
  expect(idsOf(rankSimilar(records, 'payment', { ...base, scope: 'all', project: 'DEMO' }))).toEqual(['DEMO-1', 'DEMO-2', 'DEMO-3', 'DEMO-4'])
  expect(idsOf(rankSimilar(records, 'payment', { ...base, scope: 'all', exclude: 'DEMO-1' }))).toEqual(['DEMO-2', 'DEMO-3', 'DEMO-4', 'OPS-1'])
})

test('the text of an excluded issue does not reach its parent: an epic does not match its own child', () => {
  const tree = [
    rec('DEMO-1', 'alpha epic', { type: 'Epic', level: 1 }),
    rec('DEMO-2', 'frobnicate the widget', { parent: 'DEMO-1' }),
  ]

  expect(rankSimilar(tree, 'frobnicate widget', { ...base, scope: 'all', exclude: 'DEMO-2' })).toEqual([])
})

test('limit caps the hits, and the best hit comes first', () => {
  const hits = rankSimilar(records, 'payment routing', { ...base, scope: 'all', limit: 1 })

  expect(hits.map(h => h.id)).toEqual(['DEMO-1'])
})

// --- the tool ------------------------------------------------------------------------

const KEEP = [
  rec('DEMO-1', 'payment routing fails', { created: ago(41), updated: ago(3) }),
  done('DEMO-2', 'payment page', 12, { created: ago(60), updated: ago(12) }),
  rec('DEMO-3', 'refactor logging', { created: ago(5), updated: ago(5) }),
]
const seeded = async (opts: Parameters<typeof world>[0] = {}, mirror: MirrorRecord[] = KEEP) => {
  const w = world(opts)
  await writeMirror(w.ctx, 'c1', 'DEMO', mirror, { now: NOW - HOUR, watermark: null, mode: 'full', fetched: mirror.length })
  return w
}

test('the answer holds the header, the query, the hit lines with their summary, and the threshold line', async () => {
  const w = await seeded({ settings: { similar_threshold: 0.01 } })

  const out = await similarIssuesTool(w.ctx, { text: 'payment routing' }, net())

  const lines = out.split('\n')
  expect(lines[0]).toBe('Mirror DEMO: 3 issues, synced 2026-11-12T11:00:00.000Z, 1 h ago.')
  expect(lines[1]).toBe('Ranking is text similarity, not judgment.')
  expect(lines[2]).toBe('Query: payment routing')
  expect(lines[3]).toMatch(/^1\. DEMO-1 \[Story · To Do · created 41 d ago · updated 3 d ago\] similarity \d\.\d\d \(matched: routing, payment\)$/)
  expect(lines[4]).toBe('   payment routing fails')
  expect(lines[5]).toMatch(/^2\. DEMO-2 \[Story · Done · created 60 d ago · resolved 12 d ago\] similarity \d\.\d\d \(matched: payment\)$/)
  expect(lines[6]).toBe('   payment page')
  expect(lines[lines.length - 1]).toBe('At or above the threshold (0.01): DEMO-1, DEMO-2')
})

test('with no hit at the threshold the answer says so', async () => {
  const w = await seeded({ settings: { similar_threshold: 1 } })

  const out = await similarIssuesTool(w.ctx, { text: 'payment widget' }, net())

  expect(out.split('\n').pop()).toBe('None at or above the threshold (1).')
})

test('a query that shares no term with the mirror says so, after the header', async () => {
  const w = await seeded()

  const out = await similarIssuesTool(w.ctx, { text: 'zzzunseen', scope: 'all' }, net())

  expect(out.split('\n').pop()).toBe('No issue shares a term with the query.')
  expect(out).not.toContain('threshold')
})

test('an empty answer under a scope or a project names it, so it never reads as "nothing in the mirror"', async () => {
  const w = await seeded({}, [rec('DEMO-1', 'unrelated work'), done('DEMO-2', 'payment routing', 200)])

  const recent = await similarIssuesTool(w.ctx, { text: 'payment routing' }, net())
  const open = await similarIssuesTool(w.ctx, { text: 'payment routing', scope: 'open', project: 'DEMO' }, net())

  expect(recent.split('\n').pop()).toBe('No issue shares a term with the query within scope recent.')
  expect(open.split('\n').pop()).toBe('No issue shares a term with the query within scope open, project DEMO.')
})

test('a project that the repo does not mirror, one that differs in case, and one that is unavailable each throw', async () => {
  const down = world({ projects: ['DEMO', 'OPS'], fail: (_t, args) => JSON.stringify(args).includes('OPS') })
  await writeMirror(down.ctx, 'c1', 'DEMO', KEEP, { now: NOW - HOUR, watermark: null, mode: 'full', fetched: KEEP.length })
  const w = await seeded()

  await expect(similarIssuesTool(w.ctx, { text: 'payment', project: 'OPS' }, net())).rejects.toThrow('OPS is not in jira_projects')
  await expect(similarIssuesTool(w.ctx, { text: 'payment', project: 'demo' }, net())).rejects.toThrow('demo is not in jira_projects')
  await expect(similarIssuesTool(down.ctx, { text: 'payment', project: 'OPS' }, net())).rejects.toThrow('the mirror of OPS is unavailable')
})

test('the default scope is recent: an old done issue is not listed, and scope all lists it', async () => {
  const mirror = [rec('DEMO-1', 'payment routing'), done('DEMO-2', 'payment routing', 200)]
  const w = await seeded({}, mirror)

  const recent = await similarIssuesTool(w.ctx, { text: 'payment routing' }, net())
  const all = await similarIssuesTool(w.ctx, { text: 'payment routing', scope: 'all' }, net())

  expect(recent).toContain('DEMO-1')
  expect(recent).not.toContain('DEMO-2')
  expect(all).toContain('DEMO-2')
})

test('a key reads its text from the mirror and is left out of its own results', async () => {
  const w = await seeded()

  const out = await similarIssuesTool(w.ctx, { key: 'DEMO-1' }, net())

  expect(out).toContain('Query: DEMO-1')
  expect(out).toContain('DEMO-2')
  expect(out).not.toMatch(/^\d+\. DEMO-1 /m)
  expect(w.seen.mcp).toEqual([])
})

test('a key outside the mirror reads the issue with getJiraIssue', async () => {
  const w = await seeded({ server: [issue(9, OLD, { summary: 'payment routing again' })] })

  const out = await similarIssuesTool(w.ctx, { key: 'DEMO-9' }, net())

  expect(w.seen.mcp.map(c => c.tool)).toContain('getJiraIssue')
  expect(out).toContain('Query: DEMO-9')
  expect(out).toContain('DEMO-1')
})

test('a key that differs in case is left out of its own results: the exclusion uses the key of the issue that was read', async () => {
  const w = await seeded({ live: { issues: { nodes: [issue(1, OLD, { summary: 'payment routing fails' })] } } })

  const out = await similarIssuesTool(w.ctx, { key: 'demo-1' }, net())

  expect(out).toContain('Query: demo-1')
  expect(out).toContain('DEMO-2')
  expect(out).not.toMatch(/^\d+\. DEMO-1 /m)
})

test('a read of a key that fails is an error and never an empty list', async () => {
  const w = await seeded({ server: [] })

  await expect(similarIssuesTool(w.ctx, { key: 'DEMO-9' }, net())).rejects.toThrow()
})

test('text and key together, neither of them, and a bad scope each throw', async () => {
  const w = await seeded()

  await expect(similarIssuesTool(w.ctx, { text: 'a', key: 'DEMO-1' }, net())).rejects.toThrow('text or key')
  await expect(similarIssuesTool(w.ctx, {}, net())).rejects.toThrow('text or key')
  await expect(similarIssuesTool(w.ctx, { text: 'a', scope: 'week' }, net())).rejects.toThrow('scope')
})

test('limit caps the lines, and the project filter keeps one project', async () => {
  const w = await seeded({}, [
    rec('DEMO-1', 'payment routing'),
    rec('DEMO-2', 'payment routing too'),
    rec('DEMO-3', 'payment routing three'),
  ])

  const out = await similarIssuesTool(w.ctx, { text: 'payment routing', limit: 2 }, net())
  const kept = await similarIssuesTool(w.ctx, { text: 'payment routing', project: 'DEMO' }, net())

  expect(out.match(/^\d+\. /gm)?.length).toBe(2)
  expect(kept.match(/^\d+\. /gm)?.length).toBe(3)
})
