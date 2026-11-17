import { expect, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import { boot, CREATE, CREATE_V2, METADATA, puts } from './engine-world'

const STORED = METADATA.issueTypes
const FULL_MESSAGE = (type: string) =>
  `jira-workflow: "${type}" is not an issue type of DEMO. Valid types: Story, Epic, Sub-task.`

type Out = { deny?: string; isError?: true; result?: unknown }

const create = async ($: Engine, extra: Record<string, unknown> = {}) =>
  (await $.tool.call({
    tool: CREATE,
    cloudId: 'c1',
    projectKey: 'DEMO',
    issueTypeName: 'Story',
    summary: 'x',
    ...extra,
  } as never)) as unknown as Out

const reachedCreate = (reached: string[]) => reached.filter(t => t === CREATE).length

test('a type that differs only by case passes, with no Jira call', async ($, on) => {
  const seen = await boot($, on, { cached: STORED })

  const out = await create($, { issueTypeName: 'sTORY' })

  expect(out.deny).toBeUndefined()
  expect(reachedCreate(seen.reached)).toBe(1)
  expect(seen.mcp).toEqual([])
})

test('two sites with the same project key validate against their own type lists', async ($, on) => {
  const seen = await boot($, on, {
    cached: STORED,
    metadata: { total: 1, issueTypes: [{ id: '4', name: 'Support', subtask: false }] },
  })
  expect((await create($, { cloudId: 'c2', issueTypeName: 'Story' })).deny).toContain('Valid types: Support')
  expect((await create($, { cloudId: 'c2', issueTypeName: 'Support' })).deny).toBeUndefined()
  expect((await create($, { cloudId: 'c1', issueTypeName: 'Story' })).deny).toBeUndefined()
  expect(seen.mcp.length).toBe(1)
})

test('a type that the cache lacks refreshes once, and passes when it is there now', async ($, on) => {
  const stale = STORED.filter(t => t.name !== 'Epic')
  const seen = await boot($, on, { cached: stale, connector: 'ok' })

  const out = await create($, { issueTypeName: 'Epic' })

  expect(out.deny).toBeUndefined()
  expect(reachedCreate(seen.reached)).toBe(1)
  expect(seen.mcp.map(c => c.tool)).toEqual(['getJiraProjectIssueTypesMetadata'])
  expect(puts(seen).length).toBe(1)
})

test('a type that is still absent after the refresh is denied with the valid types, and next does not run', async ($, on) => {
  const seen = await boot($, on, { cached: STORED, connector: 'ok' })

  const out = await create($, { issueTypeName: 'Task' })

  expect(out.deny).toBe(FULL_MESSAGE('Task'))
  expect(reachedCreate(seen.reached)).toBe(0)
  expect(seen.mcp.length).toBe(1)
})

test('with no cache entry the guard discovers first, and a type that is there passes', async ($, on) => {
  const seen = await boot($, on, { connector: 'ok' })

  const out = await create($, { issueTypeName: 'Epic' })

  expect(out.deny).toBeUndefined()
  expect(reachedCreate(seen.reached)).toBe(1)
  expect(seen.mcp.length).toBe(1)
  expect(puts(seen).length).toBe(1)
})

test('with no cache entry a type that is absent is denied after one fetch, not two', async ($, on) => {
  const seen = await boot($, on, { connector: 'ok' })

  const out = await create($, { issueTypeName: 'Task' })

  expect(out.deny).toBe(FULL_MESSAGE('Task'))
  expect(reachedCreate(seen.reached)).toBe(0)
  expect(seen.mcp.length).toBe(1)
})

test('a discovery that fails lets the create go on, with a toast', async ($, on) => {
  const seen = await boot($, on, { connector: 'reject' })

  const out = await create($, { issueTypeName: 'Task' })

  expect(out.deny).toBeUndefined()
  expect(reachedCreate(seen.reached)).toBe(1)
  expect(seen.toasts).toEqual(['jira-workflow: could not verify the issue type; the create goes on'])
})

test('a discovery that always rejects makes 2 Jira calls and sleeps 500 ms in all', async ($, on) => {
  const seen = await boot($, on, { connector: 'reject' })

  const out = await create($, { issueTypeName: 'Task' })

  expect(out.deny).toBeUndefined()
  expect(seen.mcp.length).toBe(2)
  expect(seen.sleeps).toEqual([500])
  expect(reachedCreate(seen.reached)).toBe(1)
})

test('a failure of the guard itself never denies the create', async ($, on) => {
  const seen = await boot($, on, { cacheGetExit: 2 })

  const out = await create($)

  expect(out.deny).toBeUndefined()
  expect(reachedCreate(seen.reached)).toBe(1)
  expect(seen.toasts.length).toBe(1)
})

test('a create that ends in an error refreshes the list and returns the result unchanged', async ($, on) => {
  const seen = await boot($, on, { cached: STORED, connector: 'ok', createFails: true })

  const out = await create($, { issueTypeName: 'Story' })

  expect(out.isError).toBe(true)
  expect(out.deny).toBeUndefined()
  expect(reachedCreate(seen.reached)).toBe(1)
  expect(seen.mcp.map(c => c.tool)).toEqual(['getJiraProjectIssueTypesMetadata'])
})

test('a refresh that fails after a failed create is ignored', async ($, on) => {
  const seen = await boot($, on, { cached: STORED, connector: 'reject', createFails: true })

  const out = await create($, { issueTypeName: 'Story' })

  expect(out.isError).toBe(true)
  expect(out.deny).toBeUndefined()
  expect(seen.toasts).toEqual([])
})

test('a call with no projectKey or no issueTypeName passes and touches nothing', async ($, on) => {
  const seen = await boot($, on, { cached: STORED, connector: 'ok' })

  await create($, { projectKey: undefined })
  await create($, { issueTypeName: undefined })

  expect(reachedCreate(seen.reached)).toBe(2)
  expect(seen.process).toEqual([])
  expect(seen.mcp).toEqual([])
  expect(seen.toasts).toEqual([])
})

test('a repo with no .jira-workflow.json passes the call, with no Jira call, no toast, and no write', async ($, on) => {
  const seen = await boot($, on, { configured: false, connector: 'ok' })

  const out = await create($, { issueTypeName: 'Task' })

  expect(out.deny).toBeUndefined()
  expect(reachedCreate(seen.reached)).toBe(1)
  expect(seen.mcp).toEqual([])
  expect(seen.toasts).toEqual([])
  expect(puts(seen)).toEqual([])
})

test('a repo with no .jira-workflow.json gets no refresh after a failed create', async ($, on) => {
  const seen = await boot($, on, { configured: false, connector: 'ok', createFails: true })

  const out = await create($, { issueTypeName: 'Task' })

  expect(out.deny).toBeUndefined()
  expect(out.isError).toBe(true)
  expect(reachedCreate(seen.reached)).toBe(1)
  expect(seen.mcp).toEqual([])
  expect(seen.toasts).toEqual([])
  expect(puts(seen)).toEqual([])
})

test('a call to another tool is not guarded', async ($, on) => {
  const seen = await boot($, on, { cached: STORED, connector: 'ok' })

  await $.tool.call({ tool: 'mcp__claude_ai_Atlassian__getJiraIssue', cloudId: 'c1', issueIdOrKey: 'DEMO-1' } as never)

  expect(seen.reached).toEqual(['mcp__claude_ai_Atlassian__getJiraIssue'])
  expect(seen.process).toEqual([])
})

// --- the V2 connector: another tool name, and issueType for issueTypeName ------------------

const createV2 = async ($: Engine, issueType: string) =>
  (await $.tool.call({
    tool: CREATE_V2,
    cloudId: 'c1',
    projectKey: 'DEMO',
    issueType,
    summary: 'x',
  } as never)) as unknown as Out

test('on the V2 connector a create whose issueType the project lacks is denied, and next does not run', async ($, on) => {
  const seen = await boot($, on, { cached: STORED, connector: 'ok', dialect: 'v2' })

  const out = await createV2($, 'Task')

  expect(out.deny).toBe(FULL_MESSAGE('Task'))
  expect(seen.reached.filter(t => t === CREATE_V2)).toEqual([])
  expect(seen.mcp.map(c => c.tool)).toEqual(['executeRead'])
})

test('on the V2 connector a create whose issueType the project has passes, with no Jira call', async ($, on) => {
  const seen = await boot($, on, { cached: STORED, dialect: 'v2' })

  const out = await createV2($, 'sTORY')

  expect(out.deny).toBeUndefined()
  expect(seen.reached.filter(t => t === CREATE_V2)).toEqual([CREATE_V2])
  expect(seen.mcp).toEqual([])
})

test('a call to another tool of the V2 connector is not guarded', async ($, on) => {
  const seen = await boot($, on, { cached: STORED, connector: 'ok', dialect: 'v2' })

  await $.tool.call({ tool: 'mcp__claude_ai_Atlassian_MCP__editJiraIssue', cloudId: 'c1', issueIdOrKey: 'DEMO-1', projectKey: 'DEMO', issueType: 'Task' } as never)

  expect(seen.reached).toEqual(['mcp__claude_ai_Atlassian_MCP__editJiraIssue'])
  expect(seen.process).toEqual([])
})
