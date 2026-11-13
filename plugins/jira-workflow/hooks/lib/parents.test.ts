import { expect, test } from 'claude-code/testing'
import { newNet } from './jira'
import { issue, NOW, OLD, world } from './jira-world'
import { writeMirror } from './mirror'
import type { MirrorRecord } from './mirror'
import { parentCandidatesTool, rankParents } from './parents'

const HOUR = 3_600_000
const net = () => newNet(10_000, { retries: 0 })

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
const epic = (key: string, summary: string, o: Partial<MirrorRecord> = {}) =>
  rec(key, summary, { type: 'Epic', level: 1, ...o })
const project = (key: string, summary: string, o: Partial<MirrorRecord> = {}) =>
  rec(key, summary, { type: 'Project', level: 2, ...o })

// --- rankParents ---------------------------------------------------------------------

test('candidates are open records one level above the issue, in any project, and never the issue itself', () => {
  const issueRec = rec('DEMO-10', 'payment routing')
  const records = [
    issueRec,
    epic('DEMO-1', 'payment routing epic'),
    epic('OPS-1', 'payment routing in ops'),
    epic('DEMO-2', 'payment routing closed', { status: 'Done', category: 'done' }),
    project('DEMO-3', 'payment routing project'),
    rec('DEMO-11', 'payment routing sibling'),
  ]

  const out = rankParents(records, issueRec, 10)

  expect(out.candidates.map(h => h.id).sort()).toEqual(['DEMO-1', 'OPS-1'])
  expect(out.total).toBe(2)
})

test('an epic whose child summary holds the rare term outranks an epic with none', () => {
  const issueRec = rec('DEMO-10', 'frobnicate the widget')
  const records = [
    issueRec,
    epic('DEMO-1', 'unrelated epic'),
    rec('DEMO-2', 'frobnicate widgets in bulk', { parent: 'DEMO-1' }),
    epic('DEMO-3', 'another unrelated epic'),
    rec('DEMO-4', 'something else', { parent: 'DEMO-3' }),
  ]

  const out = rankParents(records, issueRec, 10)

  expect(out.candidates.map(h => h.id)).toEqual(['DEMO-1'])
})

test('the current parent shows its rank over every candidate, and limit cuts only the list', () => {
  const issueRec = rec('DEMO-10', 'payment routing', { parent: 'DEMO-3' })
  const records = [
    issueRec,
    epic('DEMO-1', 'payment routing epic'),
    epic('DEMO-2', 'payment routing second epic'),
    epic('DEMO-3', 'payment'),
  ]

  const out = rankParents(records, issueRec, 1)

  expect(out.candidates.length).toBe(1)
  expect(out.total).toBe(3)
  expect(out.current).toMatchObject({ key: 'DEMO-3', why: null })
  // The rank counts over every candidate, so it can lie beyond the list that limit cut.
  expect(out.current!.rank).toBeGreaterThan(out.candidates.length)
  expect(out.current!.rank).toBeLessThanOrEqual(out.total)
  expect(out.current!.similarity).toBeGreaterThan(0)
})

test('a current parent that is not ranked says why: closed, wrong level, not in the mirror, or no shared term', () => {
  const why = (parent: MirrorRecord | undefined, key = 'DEMO-9') => {
    const issueRec = rec('DEMO-10', 'payment routing', { parent: key })
    const records = [issueRec, epic('DEMO-1', 'payment routing epic'), ...(parent === undefined ? [] : [parent])]
    return rankParents(records, issueRec, 10).current
  }

  expect(why(epic('DEMO-9', 'payment', { status: 'Done', category: 'done' }))).toMatchObject({ rank: null, why: 'closed' })
  expect(why(project('DEMO-9', 'payment'))).toMatchObject({ rank: null, why: 'not at level 1' })
  expect(why(undefined)).toMatchObject({ key: 'DEMO-9', rank: null, why: 'not in the mirror' })
  expect(why(epic('DEMO-9', 'zzzunseen words only'))).toMatchObject({ rank: null, why: 'shares no term with the issue' })
})

test('the text of the issue does not raise its own parent: the parent ranks as if the issue were not its child', () => {
  const issueRec = rec('DEMO-10', 'frobnicate the widget', { parent: 'DEMO-1' })
  const records = [issueRec, epic('DEMO-1', 'alpha epic'), epic('DEMO-2', 'frobnicate widgets for real')]

  const out = rankParents(records, issueRec, 10)

  expect(out.candidates.map(h => h.id)).toEqual(['DEMO-2'])
  expect(out.current).toMatchObject({ key: 'DEMO-1', rank: null, why: 'shares no term with the issue' })
})

test('identifiers that no other issue holds do not push out the words that a candidate shares', () => {
  const identifiers = Array.from({ length: 30 }, (_, i) => `host${i}ident`).join(' ')
  const issueRec = rec('DEMO-10', 'payment routing', { description: identifiers })
  const records = [issueRec, epic('DEMO-1', 'payment routing epic'), epic('DEMO-2', 'logging epic')]

  const out = rankParents(records, issueRec, 10)

  expect(out.candidates.map(h => h.id)).toEqual(['DEMO-1'])
})

test('a topical word that many issues share is not pushed out by words that only one other issue holds', () => {
  const rare = Array.from({ length: 30 }, (_, i) => `rareword${i}`).join(' ')
  const issueRec = rec('DEMO-10', 'quanta incident states', { parent: 'DEMO-1', description: rare })
  const records = [
    issueRec,
    epic('DEMO-1', 'quanta process updates'),
    epic('DEMO-2', 'unrelated epic'),
    rec('DEMO-11', 'notes', { description: rare }),
    ...Array.from({ length: 9 }, (_, i) => rec(`DEMO-${20 + i}`, `quanta task ${i}`)),
  ]

  const out = rankParents(records, issueRec, 10)

  expect(out.current).toMatchObject({ key: 'DEMO-1', rank: 1, why: null })
})

test('an issue with no parent has no current parent', () => {
  const issueRec = rec('DEMO-10', 'payment routing')

  expect(rankParents([issueRec, epic('DEMO-1', 'payment routing epic')], issueRec, 10).current).toBe(null)
})

test('a sub-task has no candidates and throws', () => {
  const sub = rec('DEMO-10', 'payment', { type: 'Sub-task', level: -1 })

  expect(() => rankParents([sub], sub, 10)).toThrow('a sub-task has a fixed parent type; no container candidates')
})

// --- the tool ------------------------------------------------------------------------

const seeded = async (opts: Parameters<typeof world>[0], mirror: MirrorRecord[]) => {
  const w = world(opts)
  await writeMirror(w.ctx, 'c1', 'DEMO', mirror, { now: NOW - HOUR, watermark: null, mode: 'full', fetched: mirror.length })
  return w
}

test('the answer holds the header, the candidates, and the current parent line', async () => {
  const w = await seeded({}, [
    rec('DEMO-10', 'payment routing', { parent: 'DEMO-1' }),
    epic('DEMO-1', 'payment routing epic'),
    epic('DEMO-2', 'logging epic'),
  ])

  const out = await parentCandidatesTool(w.ctx, { key: 'DEMO-10' }, net())

  const lines = out.split('\n')
  expect(lines[0]).toBe('Mirror DEMO: 3 issues, synced 2026-11-12T11:00:00.000Z, 1 h ago.')
  expect(lines[1]).toBe('Ranking is text similarity, not judgment.')
  expect(lines[2]).toBe('Issue: DEMO-10, payment routing')
  expect(lines[3]).toBe('Open issues at level 1: 2')
  expect(lines[4]).toMatch(/^1\. DEMO-1 \[Epic · To Do\] similarity \d\.\d\d \(matched: .+\)$/)
  expect(lines[5]).toBe('   payment routing epic')
  expect(lines[lines.length - 1]).toMatch(/^Current parent: DEMO-1, rank 1 of 2, similarity \d\.\d\d$/)
})

test('a parent that is closed shows as not ranked, and no parent shows none', async () => {
  const closed = await seeded({}, [
    rec('DEMO-10', 'payment routing', { parent: 'DEMO-1' }),
    epic('DEMO-1', 'payment', { status: 'Done', category: 'done' }),
    epic('DEMO-2', 'payment routing epic'),
  ])
  const none = await seeded({}, [rec('DEMO-10', 'payment routing'), epic('DEMO-2', 'payment routing epic')])

  expect((await parentCandidatesTool(closed.ctx, { key: 'DEMO-10' }, net())).split('\n').pop()).toBe(
    'Current parent: DEMO-1, not ranked: closed',
  )
  expect((await parentCandidatesTool(none.ctx, { key: 'DEMO-10' }, net())).split('\n').pop()).toBe('Current parent: none')
})

test('with no open issue one level above, the answer says so after the header', async () => {
  const w = await seeded({}, [rec('DEMO-10', 'payment routing')])

  const out = await parentCandidatesTool(w.ctx, { key: 'DEMO-10' }, net())

  expect(out).toContain('No open issue sits at level 1 in the mirrored projects.')
})

test('limit caps the listed candidates', async () => {
  const w = await seeded({}, [
    rec('DEMO-10', 'payment routing'),
    epic('DEMO-1', 'payment routing one'),
    epic('DEMO-2', 'payment routing two'),
    epic('DEMO-3', 'payment routing three'),
  ])

  const out = await parentCandidatesTool(w.ctx, { key: 'DEMO-10', limit: 2 }, net())

  expect(out.match(/^\d+\. /gm)?.length).toBe(2)
  expect(out).toContain('Open issues at level 1: 3')
})

test('a sub-task, a missing key, and a key that cannot be read each throw with their reason', async () => {
  const w = await seeded({ server: [] }, [rec('DEMO-11', 'sub of something', { type: 'Sub-task', level: -1 })])

  await expect(parentCandidatesTool(w.ctx, { key: 'DEMO-11' }, net())).rejects.toThrow('a sub-task has a fixed parent type')
  await expect(parentCandidatesTool(w.ctx, {}, net())).rejects.toThrow('key')
  await expect(parentCandidatesTool(w.ctx, { key: 'DEMO-99' }, net())).rejects.toThrow()
})

test('an issue outside the mirror is read with getJiraIssue', async () => {
  const w = await seeded({ server: [issue(10, OLD, { summary: 'payment routing' })] }, [epic('DEMO-1', 'payment routing epic')])

  const out = await parentCandidatesTool(w.ctx, { key: 'DEMO-10' }, net())

  expect(w.seen.mcp.map(c => c.tool)).toContain('getJiraIssue')
  expect(out).toContain('Issue: DEMO-10, payment routing')
  expect(out).toContain('1. DEMO-1 [Epic')
})
