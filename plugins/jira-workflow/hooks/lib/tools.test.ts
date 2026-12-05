import { expect, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import { boot, puts } from './engine-world'
import { queriesNotApplicable } from './fixtures'
import { packShards, SCHEMA } from './mirror'
import type { MirrorRecord } from './mirror'

const TOOL = 'mcp__jira-workflow__issue_types'

type Outcome = { result: { type: string; text: string }[]; isError?: true }

const call = async ($: Engine, input: Record<string, unknown> = { project: 'DEMO' }) =>
  (await $.tool.call({ tool: TOOL, ...input } as never)) as unknown as Outcome

test('session.start registers seven workflow tools including issue_brief', async ($, on) => {
  const seen = await boot($, on)
  const names = seen.registered.map(spec => spec.name)

  expect(names).toContain('issue_brief')
  expect(names.length).toBe(7)
})

test('the tool registers on session.start with isDeferred false', async ($, on) => {
  const seen = await boot($, on)

  const spec = seen.registered.find(s => s.name === 'issue_types')
  expect(spec).toBeDefined()
  expect(spec?.isDeferred).toBe(false)
  expect(spec?.inputSchema).toMatchObject({ type: 'object', required: ['project'] })
})

test('the issue_types tool returns one text block that names every type', async ($, on) => {
  await boot($, on, { connector: 'ok' })

  const out = await call($, { project: 'DEMO', cloud_id: 'c1' })

  expect(out.isError).toBeUndefined()
  expect(out.result.length).toBe(1)
  expect(out.result[0]?.type).toBe('text')
  for (const name of ['Story', 'Epic', 'Sub-task']) expect(out.result[0]?.text).toContain(name)
})

test('a connector failure becomes an isError result and puts nothing', async ($, on) => {
  const seen = await boot($, on, { connector: 'reject' })

  const out = await call($, { project: 'DEMO', cloud_id: 'c1' })

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toMatch(/^unavailable: /)
  expect(puts(seen)).toEqual([])
})

test('a tool call gets a fresh pace of TOOL_PACE_MS', async ($, on) => {
  const seen = await boot($, on, { connector: 'reject' })

  await call($, { project: 'DEMO', cloud_id: 'c1' })
  expect(seen.sleeps).toEqual([2000, 2000, 2000])
  expect(seen.mcp.length).toBe(4)

  // The first call spent its whole pace of 6000 ms. A shared pace would leave the
  // second call no retry, so it would make one call and no pause.
  await call($, { project: 'DEMO', cloud_id: 'c1' })
  expect(seen.sleeps).toEqual([2000, 2000, 2000, 2000, 2000, 2000])
  expect(seen.mcp.length).toBe(8)
})

test('a tool call in an unconfigured repo returns the jira-setup error and makes no Jira call', async ($, on) => {
  const seen = await boot($, on, { configured: false, connector: 'ok' })

  const out = await call($, { project: 'DEMO', cloud_id: 'c1' })

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toBe('no .jira-workflow.json at /work; run jira-setup')
  expect(seen.mcp).toEqual([])
  expect(puts(seen)).toEqual([])
})

test('a tool call without a project returns an isError result', async ($, on) => {
  await boot($, on, { connector: 'ok' })

  const out = await call($, {})

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toContain('project')
})

// --- review_fetch ----------------------------------------------------------------------

const REVIEW = 'mcp__jira-workflow__review_fetch'

const callReview = async ($: Engine, input: Record<string, unknown> = { project: 'DEMO', cloud_id: 'c1' }) =>
  (await $.tool.call({ tool: REVIEW, ...input } as never)) as unknown as Outcome

// The scripts answer from the recorded fixtures. `queries` says that no hierarchy applies, so
// the run ends before any page. The status is still one real result of the tool.
const scripts = (argv: readonly string[]) => {
  if (argv[0] === 'mktemp') return { exitCode: 0, stdout: '/work\n' }
  if (argv[1]?.endsWith('jw-review.sh') && argv[2] === 'queries') return queriesNotApplicable
  return undefined
}

test('the review_fetch tool registers on session.start with isDeferred false', async ($, on) => {
  const seen = await boot($, on)

  const spec = seen.registered.find(s => s.name === 'review_fetch')
  expect(spec?.isDeferred).toBe(false)
  expect(spec?.inputSchema).toMatchObject({ type: 'object', required: ['project'] })
})

test('the review_fetch tool returns one text block with the status JSON', async ($, on) => {
  const seen = await boot($, on, { connector: 'ok', process: scripts })

  const out = await callReview($)

  expect(out.isError).toBeUndefined()
  expect(out.result.length).toBe(1)
  expect(out.result[0]?.type).toBe('text')
  expect(JSON.parse(out.result[0]!.text)).toEqual({ ok: true, applies: false })
  expect(seen.written['/work/types.json']).toBeDefined()
})

test('the review_fetch tool sets isError true on ok false, and the text holds the failure object', async ($, on) => {
  await boot($, on, { connector: 'reject', process: scripts })

  const out = await callReview($)

  expect(out.isError).toBe(true)
  const status = JSON.parse(out.result[0]!.text)
  expect(status).toMatchObject({ ok: false, query: 'types', workdir: '/work' })
  expect(status.reason).toMatch(/^connector: /)
})

test('the review_fetch tool resumes from a failure object, and returns a non-resumable one unchanged', async ($, on) => {
  const seen = await boot($, on, { connector: 'ok', process: scripts })
  const previous = {
    ok: false,
    query: 'containers',
    reason: 'cursor_repeat',
    complete: [],
    counts: { containers: 120 },
    saved: [{ query: 'containers', page: 1, path: '/old/containers-1.json' }],
    workdir: '/old',
  }

  const out = await callReview($, { project: 'DEMO', cloud_id: 'c1', previous })

  expect(out.isError).toBe(true)
  expect(JSON.parse(out.result[0]!.text)).toEqual(previous)
  expect(seen.mcp).toEqual([])
})

test('the review_fetch tool refuses a previous that is not a failure object', async ($, on) => {
  const seen = await boot($, on, { connector: 'ok', process: scripts })

  const out = await callReview($, { project: 'DEMO', cloud_id: 'c1', previous: { ok: false, workdir: 7 } })

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toContain('previous')
  expect(seen.mcp).toEqual([])
})

test('the review_fetch tool in an unconfigured repo returns the jira-setup error and makes no Jira call', async ($, on) => {
  const seen = await boot($, on, { configured: false, connector: 'ok', process: scripts })

  const out = await callReview($)

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toBe('no .jira-workflow.json at /work; run jira-setup')
  expect(seen.mcp).toEqual([])
})

// --- similar_issues --------------------------------------------------------------------

const SIMILAR = 'mcp__jira-workflow__similar_issues'
const NOW = 1_700_000_000_000
const DIR = '/h/.claude/jira-workflow/mirror/c1/DEMO'
const record = (n: number, summary: string): MirrorRecord => ({
  key: `DEMO-${n}`,
  project: 'DEMO',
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
})
/** The files of a mirror that synced an hour before NOW. */
const mirrorFiles = (records: MirrorRecord[]) => ({
  [`${DIR}/meta.json`]: JSON.stringify({
    schema: SCHEMA,
    project: 'DEMO',
    generation: '1',
    syncedAt: new Date(NOW - 3_600_000).toISOString(),
    watermark: null,
    count: records.length,
    shards: ['g1-0.jsonl'],
    mode: 'full',
    fetched: records.length,
  }),
  [`${DIR}/g1-0.jsonl`]: packShards(records).join(''),
})
const similar = async ($: Engine, input: Record<string, unknown>) =>
  (await $.tool.call({ tool: SIMILAR, ...input } as never)) as unknown as Outcome

test('the similar_issues tool registers on session.start with isDeferred false', async ($, on) => {
  const seen = await boot($, on)

  const spec = seen.registered.find(s => s.name === 'similar_issues')
  expect(spec).toBeDefined()
  expect(spec?.isDeferred).toBe(false)
  expect(spec?.inputSchema).toMatchObject({ type: 'object' })
})

test('the similar_issues tool returns one text block with the header and the hits', async ($, on) => {
  await boot($, on, { files: mirrorFiles([record(1, 'payment routing fails'), record(2, 'refactor logging')]), now: NOW })

  const out = await similar($, { text: 'payment routing' })

  expect(out.isError).toBeUndefined()
  expect(out.result.length).toBe(1)
  expect(out.result[0]?.type).toBe('text')
  expect(out.result[0]?.text).toContain('Mirror DEMO: 2 issues, synced 2023-11-14T21:13:20.000Z, 1 h ago.')
  expect(out.result[0]?.text).toContain('Ranking is text similarity, not judgment.')
  expect(out.result[0]?.text).toContain('1. DEMO-1 [Story · To Do')
})

test('a similar_issues call with neither text nor key returns an isError result', async ($, on) => {
  await boot($, on, { files: mirrorFiles([record(1, 'payment')]), now: NOW })

  const out = await similar($, {})

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toContain('text or key')
})

test('a similar_issues call in an unconfigured repo returns the jira-setup error and makes no Jira call', async ($, on) => {
  const seen = await boot($, on, { configured: false, connector: 'ok' })

  const out = await similar($, { text: 'payment' })

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toContain('jira-setup')
  expect(seen.mcp).toEqual([])
})

// --- parent_candidates -----------------------------------------------------------------

const PARENTS = 'mcp__jira-workflow__parent_candidates'
const parents = async ($: Engine, input: Record<string, unknown>) =>
  (await $.tool.call({ tool: PARENTS, ...input } as never)) as unknown as Outcome

test('the parent_candidates tool registers on session.start with isDeferred false and requires key', async ($, on) => {
  const seen = await boot($, on)

  const spec = seen.registered.find(s => s.name === 'parent_candidates')
  expect(spec?.isDeferred).toBe(false)
  expect(spec?.inputSchema).toMatchObject({ type: 'object', required: ['key'] })
})

test('the parent_candidates tool returns one text block with the candidates', async ($, on) => {
  const epic = { ...record(1, 'payment routing epic'), type: 'Epic', level: 1 }
  await boot($, on, { files: mirrorFiles([record(10, 'payment routing'), epic]), now: NOW })

  const out = await parents($, { key: 'DEMO-10' })

  expect(out.isError).toBeUndefined()
  expect(out.result.length).toBe(1)
  expect(out.result[0]?.type).toBe('text')
  expect(out.result[0]?.text).toContain('Ranking is text similarity, not judgment.')
  expect(out.result[0]?.text).toContain('1. DEMO-1 [Epic')
})

test('a parent_candidates call for a sub-task returns an isError result', async ($, on) => {
  const sub = { ...record(10, 'a sub-task'), type: 'Sub-task', level: -1 }
  await boot($, on, { files: mirrorFiles([sub]), now: NOW })

  const out = await parents($, { key: 'DEMO-10' })

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toContain('sub-task')
})

// --- chain_context ---------------------------------------------------------------------

const CHAIN = 'mcp__jira-workflow__chain_context'
const chain = async ($: Engine, input: Record<string, unknown>) =>
  (await $.tool.call({ tool: CHAIN, ...input } as never)) as unknown as Outcome

test('the chain_context tool registers on session.start with isDeferred false and requires key', async ($, on) => {
  const seen = await boot($, on)

  const spec = seen.registered.find(s => s.name === 'chain_context')
  expect(spec?.isDeferred).toBe(false)
  expect(spec?.inputSchema).toMatchObject({ type: 'object', required: ['key'] })
})

test('the chain_context tool returns one text block with the ancestors and the sections', async ($, on) => {
  const story = { ...record(10, 'Fix routing'), parent: 'DEMO-3' }
  const epic = { ...record(3, 'Routing epic'), type: 'Epic', level: 1 }
  await boot($, on, { files: mirrorFiles([story, epic]), now: NOW })

  const out = await chain($, { key: 'DEMO-10' })

  expect(out.isError).toBeUndefined()
  expect(out.result.length).toBe(1)
  expect(out.result[0]?.type).toBe('text')
  expect(out.result[0]?.text).toContain('Quote these lines exactly.')
  expect(out.result[0]?.text).toContain('DEMO-3 Epic "Routing epic" [To Do] (source: mirror)')
  expect(out.result[0]?.text).toContain('  purpose: Ship it.')
})

test('a chain_context call for a key that cannot be read returns an isError result', async ($, on) => {
  await boot($, on, { files: mirrorFiles([record(10, 'Fix routing')]), now: NOW, connector: 'ok' })

  const out = await chain($, { key: 'DEMO-99' })

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toContain('DEMO-99')
})

// --- superseded_scan -------------------------------------------------------------------

const SUPERSEDED = 'mcp__jira-workflow__superseded_scan'
const scan = async ($: Engine, input: Record<string, unknown>) =>
  (await $.tool.call({ tool: SUPERSEDED, ...input } as never)) as unknown as Outcome

test('the superseded_scan tool registers on session.start with isDeferred false and requires project', async ($, on) => {
  const seen = await boot($, on)

  const spec = seen.registered.find(s => s.name === 'superseded_scan')
  expect(spec?.isDeferred).toBe(false)
  expect(spec?.inputSchema).toMatchObject({ type: 'object', required: ['project'] })
})

test('the superseded_scan tool returns one text block, with a pair or the sentence for none', async ($, on) => {
  // The clock stands at 2023-11-14. The first issue last changed in early 2022, so it is old.
  const old = { ...record(1, 'frobnicate the payment widget'), created: '2022-01-01T00:00:00.000+0000', updated: '2022-02-01T00:00:00.000+0000' }
  const newer = { ...record(2, 'frobnicate payment widgets'), created: '2023-11-01T00:00:00.000+0000', updated: '2023-11-10T00:00:00.000+0000' }
  await boot($, on, { files: mirrorFiles([old, newer]), now: NOW })

  const out = await scan($, { project: 'DEMO' })

  expect(out.isError).toBeUndefined()
  expect(out.result.length).toBe(1)
  expect(out.result[0]?.type).toBe('text')
  expect(out.result[0]?.text).toContain('Ranking is text similarity, not judgment.')
  expect(out.result[0]?.text).toMatch(/Hints only\.|No old open issue has a close newer match\./)
})

test('a superseded_scan call with no project returns an isError result', async ($, on) => {
  await boot($, on, { files: mirrorFiles([record(1, 'payment')]), now: NOW })

  const out = await scan($, {})

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toContain('project')
})
