import { expect, test } from 'claude-code/testing'
import { CAVEAT, docsOf, liveIssue, loadCorpus } from './corpus'
import { ConnectorError, newNet } from './jira'
import { DIR, issue, NOW, OLD, world } from './jira-world'
import { toRecord, writeMirror } from './mirror'
import type { MirrorRecord } from './mirror'
import { rankSimilar } from './similar'
import { FIELDS } from './sync'

const HOUR = 3_600_000
const net = () => newNet(10_000, { retries: 0 })
const levels = new Map([['Story', 0], ['Epic', 1]])

/** A mirror that an earlier sync wrote `ago` ms before NOW. */
const seed = (
  ctx: ReturnType<typeof world>['ctx'],
  project: string,
  numbers: number[],
  ago: number,
) =>
  writeMirror(
    ctx,
    'c1',
    project,
    numbers.map(n => toRecord(issue(n, OLD, {}, project), project, levels)),
    { now: NOW - ago, watermark: '2026-11-10T00:30:00.000+0000', mode: 'full', fetched: numbers.length },
  )
const searchCalls = (seen: { mcp: { tool: string }[] }) => seen.mcp.filter(c => c.tool === 'searchJiraIssuesUsingJql')

test('a fresh mirror makes no Jira call and no toast, and the cloud ID names its directory', async () => {
  const w = world({ server: [issue(1), issue(2)] })
  await seed(w.ctx, 'DEMO', [1, 2], HOUR)

  const corpus = await loadCorpus(w.ctx, {}, net())

  expect(w.seen.mcp).toEqual([])
  expect(w.seen.toasts).toEqual([])
  expect(corpus.records.map(r => r.key)).toEqual(['DEMO-1', 'DEMO-2'])
  // Every file sits in the project directory, except the .gitignore of the mirror root.
  const ignore = DIR.replace(/\/c1\/DEMO$/, '/.gitignore')
  expect(Object.keys(w.files).every(p => p.startsWith(DIR) || p === ignore)).toBe(true)
  expect(corpus.header).toEqual([
    'Mirror DEMO: 2 issues, synced 2026-11-12T11:00:00.000Z, 1 h ago.',
    CAVEAT,
  ])
  expect(corpus.now).toBe(NOW)
  expect(corpus.settings.max_age_hours).toBe(12)
  expect(corpus.unavailable).toEqual([])
  expect(corpus.projects).toEqual(['DEMO'])
})

test('an old mirror syncs, and the sync shows a toast first', async () => {
  const w = world({ server: [issue(1), issue(2), issue(3)] })
  await seed(w.ctx, 'DEMO', [1, 2], 13 * HOUR)

  const corpus = await loadCorpus(w.ctx, {}, net())

  expect(w.seen.toasts).toEqual(['jira-workflow: syncing the DEMO mirror'])
  expect(searchCalls(w.seen).length).toBeGreaterThan(0)
  expect(corpus.records.length).toBe(3)
  expect(corpus.header[0]).toBe('Mirror DEMO: 3 issues, synced 2026-11-12T12:00:00.000Z, 0 h ago.')
})

test('refresh syncs a fresh mirror', async () => {
  const w = world({ server: [issue(1), issue(2)] })
  await seed(w.ctx, 'DEMO', [1, 2], HOUR)

  await loadCorpus(w.ctx, { refresh: true }, net())

  expect(searchCalls(w.seen).length).toBeGreaterThan(0)
  expect(w.seen.toasts.length).toBe(1)
})

test('a mirror that cannot be read syncs in full', async () => {
  const w = world({ server: [issue(1), issue(2)] })
  await seed(w.ctx, 'DEMO', [1], HOUR)
  w.files[`${DIR}/meta.json`] = '{not json'

  const corpus = await loadCorpus(w.ctx, {}, net())

  expect(corpus.records.length).toBe(2)
})

test('a failed sync with an old mirror gives a stale line and still returns the records', async () => {
  const state = world({ server: [issue(1), issue(2)] })
  await seed(state.ctx, 'DEMO', [1, 2], 13 * HOUR)
  const down = world({ reject: true, files: state.files })

  const corpus = await loadCorpus(down.ctx, {}, net())

  expect(corpus.records.length).toBe(2)
  expect(corpus.header[0]).toMatch(/^Mirror DEMO is stale: unavailable: .+ Showing the sync of 2026-11-11T23:00:00\.000Z, 13 h ago\.$/)
  expect(corpus.unavailable).toEqual([])
})

test('the age of a stale mirror reads in days from 48 hours', async () => {
  const state = world({ server: [issue(1)] })
  await seed(state.ctx, 'DEMO', [1], 50 * HOUR)
  const down = world({ reject: true, files: state.files })

  const corpus = await loadCorpus(down.ctx, {}, net())

  expect(corpus.header[0]).toContain('2 d ago.')
})

test('a project with no mirror and a failed sync is unavailable, and the others still return', async () => {
  const w = world({
    projects: ['DEMO', 'OPS'],
    server: [issue(1), issue(2)],
    fail: (_tool, args) => JSON.stringify(args).includes('OPS'),
  })
  await seed(w.ctx, 'DEMO', [1, 2], HOUR)

  const corpus = await loadCorpus(w.ctx, {}, net())

  expect(corpus.records.map(r => r.key)).toEqual(['DEMO-1', 'DEMO-2'])
  expect(corpus.unavailable.map(u => u.project)).toEqual(['OPS'])
  expect(corpus.header[0]).toBe('Mirror DEMO: 2 issues, synced 2026-11-12T11:00:00.000Z, 1 h ago.')
  expect(corpus.header[1]).toMatch(/^Mirror OPS: unavailable: .+/)
  expect(corpus.header).toContain('This answer leaves out OPS.')
  expect(corpus.header[corpus.header.length - 1]).toBe(CAVEAT)
})

test('when every project is unavailable the load throws and names every reason', async () => {
  const w = world({ projects: ['DEMO', 'OPS'], reject: true })

  const error = await loadCorpus(w.ctx, {}, net()).then(
    () => undefined,
    (e: unknown) => e as Error,
  )

  expect(error?.message).toContain('DEMO')
  expect(error?.message).toContain('OPS')
  expect(error?.message).toContain('unavailable')
})

test('a jira_projects value that is not a project key throws and names the value', async () => {
  const w = world({ projects: ['DEMO', '..'] })

  await expect(loadCorpus(w.ctx, {}, net())).rejects.toThrow('jira_projects holds ".." which is not a project key')
})

// --- docsOf --------------------------------------------------------------------------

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
  description: `${summary} body`,
  truncated: false,
  labels: [],
  parent: null,
  created: null,
  updated: null,
  ...o,
})

test('docsOf adds the summaries of the children to a container and to no other record', () => {
  const docs = docsOf([
    rec('DEMO-1', 'Epic one', { level: 1, type: 'Epic' }),
    rec('DEMO-2', 'First child', { parent: 'DEMO-1' }),
    rec('DEMO-3', 'Second child', { parent: 'DEMO-1' }),
    rec('DEMO-4', 'Lone story'),
  ])

  expect(docs.map(d => d.id)).toEqual(['DEMO-1', 'DEMO-2', 'DEMO-3', 'DEMO-4'])
  expect(docs[0]!.body).toBe('Epic one body\nFirst child\nSecond child')
  expect(docs[1]!.body).toBe('First child body')
  expect(docs[3]!.body).toBe('Lone story body')
})

// --- liveIssue -----------------------------------------------------------------------

test('liveIssue reads one issue by key with the sync fields, and returns its record', async () => {
  const w = world({ server: [issue(9, OLD, { summary: 'Live one' })] })

  const record = await liveIssue(w.ctx, 'DEMO-9', net())

  expect(record.key).toBe('DEMO-9')
  expect(record.summary).toBe('Live one')
  expect(record.project).toBe('DEMO')
  const call = w.seen.mcp.find(c => c.tool === 'getJiraIssue')!
  expect(call.args).toEqual({ cloudId: 'c1', issueIdOrKey: 'DEMO-9', fields: FIELDS })
})

test('liveIssue keeps the whole description of a long issue and does not mark it as cut', async () => {
  const body = `Purpose\n${'x'.repeat(4500)}\nKPIs\nlatency under 5 ms`
  const w = world({ server: [issue(9, OLD, { description: body })] })

  const record = await liveIssue(w.ctx, 'DEMO-9', net())

  expect(record.description.length).toBeGreaterThan(4500)
  expect(record.description).toContain('KPIs\nlatency under 5 ms')
  expect(record.truncated).toBe(false)
})

test('liveIssue throws tool_error for a reply that is not an issue, and for a read that fails', async () => {
  const odd = world({ live: { issues: [] } })
  await expect(liveIssue(odd.ctx, 'DEMO-9', net())).rejects.toThrow(ConnectorError)
  const empty = world({ live: { issues: { nodes: [] } } })
  await expect(liveIssue(empty.ctx, 'DEMO-9', net())).rejects.toThrow(ConnectorError)

  const missing = world({ server: [] })
  await expect(liveIssue(missing.ctx, 'DEMO-9', net())).rejects.toThrow(ConnectorError)
})

// --- time ----------------------------------------------------------------------------

test('loading and ranking a 5,000-record mirror ends in under 3,000 ms', async () => {
  const w = world({ server: [] })
  const words = Array.from({ length: 2000 }, (_, i) => `w${i.toString(36)}x`)
  let s = 11
  const next = () => (s = (s * 1664525 + 1013904223) % 4294967296) / 4294967296
  const records = Array.from({ length: 5000 }, (_, i) =>
    rec(`DEMO-${i + 1}`, Array.from({ length: 8 }, () => words[Math.floor(next() ** 2 * words.length)]!).join(' '), {
      description: Array.from({ length: 112 }, () => words[Math.floor(next() ** 2 * words.length)]!).join(' '),
    }),
  )
  await writeMirror(w.ctx, 'c1', 'DEMO', records, { now: NOW - HOUR, watermark: null, mode: 'full', fetched: 5000 })

  const started = Date.now()
  const corpus = await loadCorpus(w.ctx, {}, net())
  const hits = rankSimilar(corpus.records, records[7]!.summary, { scope: 'all', now: NOW, limit: 8 })
  const took = Date.now() - started

  expect(corpus.records.length).toBe(5000)
  expect(hits.length).toBe(8)
  expect(took).toBeLessThan(3000)
})
