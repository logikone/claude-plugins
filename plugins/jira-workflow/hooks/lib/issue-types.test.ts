import { expect, test } from 'claude-code/testing'
import { fakeCtx, fakeProcess, ran, scriptArgv } from './fake-ctx'
import { only } from './connector-world'
import { ConnectorError, newNet } from './jira'
import { discoverIssueTypes, issueTypes, issueTypesTool, levelsOf } from './issue-types'

// A trimmed copy of the live getJiraProjectIssueTypesMetadata reply.
const METADATA = {
  startAt: 0,
  maxResults: 200,
  total: 3,
  issueTypes: [
    { id: '10075', name: 'Story', description: 'x', subtask: false, hierarchyLevel: 0, iconUrl: 'u' },
    { id: '10000', name: 'Epic', description: 'y', subtask: false, hierarchyLevel: 1, iconUrl: 'u' },
    { id: '10076', name: 'Sub-task', description: 'z', subtask: true, hierarchyLevel: -1, iconUrl: 'u' },
  ],
}
const STORED = [
  { id: '10075', name: 'Story', subtask: false, hierarchyLevel: 0 },
  { id: '10000', name: 'Epic', subtask: false, hierarchyLevel: 1 },
  { id: '10076', name: 'Sub-task', subtask: true, hierarchyLevel: -1 },
]

// A fake `$`: a cache that holds `cached` for DEMO, and a connector that answers `reply`.
const world = (cached: unknown | undefined, reply: unknown | Error) => {
  const { process, calls } = fakeProcess(argv => {
    if (argv[2] === 'cloud-id' && argv[3] === 'get') return ran('c1\n')
    if (argv[3] !== 'issue-types' && argv[2] !== 'issue-types') return undefined
    if (argv.includes('get')) return cached === undefined ? ran('', 1) : ran(JSON.stringify(cached))
    if (argv.includes('put')) return ran()
    return undefined
  })
  const mcpCalls: { tool: string; args: unknown }[] = []
  const ctx = fakeCtx({
    process,
    mcp: {
      call: only('v1', async (_server: string, tool: string, args: unknown) => {
        mcpCalls.push({ tool, args })
        if (reply instanceof Error) throw reply
        return { content: [{ type: 'text', text: JSON.stringify(reply) }], isError: false }
      }),
    },
    clock: { sleep: async () => {} },
  })
  return { ctx, calls, mcpCalls }
}

const puts = (calls: (readonly string[])[]) => calls.filter(argv => argv.includes('put'))

test('issueTypes on a cache miss calls Jira once and puts the list', async () => {
  const { ctx, calls, mcpCalls } = world(undefined, METADATA)

  const got = await issueTypes(ctx, { project: 'DEMO', cloud_id: 'c1' }, newNet(10_000))

  expect(got).toEqual({ types: STORED, source: 'jira' })
  expect(mcpCalls).toEqual([
    { tool: 'getJiraProjectIssueTypesMetadata', args: { cloudId: 'c1', projectIdOrKey: 'DEMO', maxResults: 200 } },
  ])
  expect(puts(calls)).toEqual([scriptArgv('jw-cache.sh', 'issue-types', 'put', 'DEMO', JSON.stringify(STORED), '--site', 'c1')])
})

test('issueTypes on a hit makes no Jira call', async () => {
  const { ctx, calls, mcpCalls } = world(STORED, METADATA)

  const got = await issueTypes(ctx, { project: 'DEMO' }, newNet(10_000))

  expect(got).toEqual({ types: STORED, source: 'cache' })
  expect(mcpCalls).toEqual([])
  expect(puts(calls)).toEqual([])
})

test('refresh true calls Jira even on a hit', async () => {
  const { ctx, mcpCalls } = world([{ id: '1', name: 'Old', subtask: false, hierarchyLevel: 0 }], METADATA)

  const got = await issueTypes(ctx, { project: 'DEMO', cloud_id: 'c1', refresh: true }, newNet(10_000))

  expect(got.source).toBe('jira')
  expect(got.types.map(t => t.name)).toEqual(['Story', 'Epic', 'Sub-task'])
  expect(mcpCalls.length).toBe(1)
})

test('a reply with no issueTypes throws ConnectorError tool_error, and nothing is put', async () => {
  const { ctx, calls } = world(undefined, { startAt: 0, total: 0 })

  const error = await issueTypes(ctx, { project: 'DEMO', cloud_id: 'c1' }, newNet(10_000)).then(
    () => undefined,
    (e: unknown) => e,
  )

  expect(error).toBeInstanceOf(ConnectorError)
  expect((error as ConnectorError).reason).toBe('tool_error')
  expect(puts(calls)).toEqual([])
})

test('a reply whose total exceeds the entries returned throws tool_error', async () => {
  const { ctx } = world(undefined, { ...METADATA, total: 250 })

  const error = await discoverIssueTypes(ctx, 'c1', 'DEMO', newNet(10_000)).then(
    () => undefined,
    (e: unknown) => e,
  )

  expect(error).toBeInstanceOf(ConnectorError)
  expect((error as ConnectorError).reason).toBe('tool_error')
  expect((error as ConnectorError).message).toContain('250')
})

test('a connector failure throws and puts nothing', async () => {
  const { ctx, calls } = world(undefined, new Error('connector gone'))

  const error = await issueTypes(ctx, { project: 'DEMO', cloud_id: 'c1' }, newNet(10_000)).then(
    () => undefined,
    (e: unknown) => e,
  )

  expect((error as ConnectorError).reason).toBe('unavailable')
  expect(puts(calls)).toEqual([])
})

// --- the V2 connector: a type listing with no hierarchy level ---------------------------

// A fake V2 `$`. The listing holds Story, Epic, Sub-task, and Program, with no level. A search
// answers the probe for one issue type: an issue of that type with its level, or no issue.
const LISTING = [
  { id: '10075', name: 'Story', description: 'x', subtask: false },
  { id: '10000', name: 'Epic', description: 'y', subtask: false },
  { id: '10076', name: 'Sub-task', description: 'z', subtask: true },
  { id: '10093', name: 'Program', description: 'p', subtask: false },
]
const v2World = (cached: unknown | undefined, levels: Record<string, number>) => {
  const { process, calls } = fakeProcess(argv => {
    if (argv[2] !== 'issue-types') return undefined
    if (argv.includes('get')) return cached === undefined ? ran('', 1) : ran(JSON.stringify(cached))
    if (argv.includes('put')) return ran()
    return undefined
  })
  const mcpCalls: { tool: string; args: Record<string, unknown> }[] = []
  const text = (value: unknown) => ({ content: [{ type: 'text', text: JSON.stringify(value) }], isError: false })
  const ctx = fakeCtx({
    process,
    mcp: {
      call: only('v2', async (_server: string, tool: string, args: Record<string, unknown>) => {
        mcpCalls.push({ tool, args })
        if (tool === 'executeRead') return text({ data: { issueTypes: LISTING, total: LISTING.length, startAt: 0, maxResults: 200 } })
        const type = /issuetype = "([^"]+)"/.exec(String(args.jql))?.[1]
        const level = type === undefined ? undefined : levels[type]
        const nodes = level === undefined ? [] : [{ key: 'DEMO-1', fields: { issuetype: { name: type, hierarchyLevel: level } } }]
        return text({ issues: { nodes } })
      }),
    },
    clock: { sleep: async () => {} },
  })
  return { ctx, calls, mcpCalls }
}
const probes = (mcpCalls: { tool: string; args: Record<string, unknown> }[]) =>
  mcpCalls.filter(c => c.tool === 'searchJiraIssuesUsingJql')

test('on the V2 connector each type is probed once for its level: -1 for a sub-task with no probe, null when the project holds no issue of the type', async () => {
  const { ctx, mcpCalls } = v2World(undefined, { Story: 0, Epic: 1 })

  const types = await discoverIssueTypes(ctx, 'c1', 'DEMO', newNet(10_000), { levels: true })

  expect(types).toEqual([
    { id: '10075', name: 'Story', subtask: false, hierarchyLevel: 0 },
    { id: '10000', name: 'Epic', subtask: false, hierarchyLevel: 1 },
    { id: '10076', name: 'Sub-task', subtask: true, hierarchyLevel: -1 },
    { id: '10093', name: 'Program', subtask: false, hierarchyLevel: null },
  ])
  expect(mcpCalls[0]).toEqual({
    tool: 'executeRead',
    args: { name: 'listJiraProjectIssueTypesMetadata', cloudId: 'c1', inputs: { projectIdOrKey: 'DEMO', maxResults: 200 } },
  })
  expect(probes(mcpCalls).map(c => c.args)).toEqual(
    ['Story', 'Epic', 'Program'].map(type => ({
      cloudId: 'c1',
      jql: `project = "DEMO" AND issuetype = "${type}" ORDER BY key ASC`,
      fields: ['issuetype'],
      maxResults: 1,
    })),
  )
})

test('without levels no probe runs, and a type that the listing gives no level has none', async () => {
  const { ctx, mcpCalls } = v2World(undefined, { Story: 0, Epic: 1 })

  const types = await discoverIssueTypes(ctx, 'c1', 'DEMO', newNet(10_000))

  expect(probes(mcpCalls)).toEqual([])
  expect(types.map(t => [t.name, t.hierarchyLevel])).toEqual([
    ['Story', undefined],
    ['Epic', undefined],
    ['Sub-task', -1],
    ['Program', undefined],
  ])
})

test('a listing that carries the levels is not probed, with levels or without', async () => {
  const { ctx, mcpCalls } = world(undefined, METADATA)

  const types = await discoverIssueTypes(ctx, 'c1', 'DEMO', newNet(10_000), { levels: true })

  expect(types).toEqual(STORED)
  expect(mcpCalls.map(c => c.tool)).toEqual(['getJiraProjectIssueTypesMetadata'])
})

test('a probe that fails throws, and the list is not put', async () => {
  const { process, calls } = fakeProcess(argv => (argv[2] === 'issue-types' ? (argv.includes('get') ? ran('', 1) : ran()) : undefined))
  const ctx = fakeCtx({
    process,
    mcp: {
      call: only('v2', async (_server: string, tool: string) =>
        tool === 'executeRead'
          ? { content: [{ type: 'text', text: JSON.stringify({ data: { issueTypes: LISTING, total: 4 } }) }], isError: false }
          : { content: [{ type: 'text', text: 'boom' }], isError: true },
      ),
    },
    clock: { sleep: async () => {} },
  })

  await expect(issueTypes(ctx, { project: 'DEMO', cloud_id: 'c1', levels: true }, newNet(10_000, { retries: 0 }))).rejects.toThrow(ConnectorError)
  expect(puts(calls)).toEqual([])
})

test('issueTypes with levels discovers again when the cached list lacks a level, and keeps a list that has them, null included', async () => {
  const lacking = [
    { id: '10075', name: 'Story', subtask: false },
    { id: '10076', name: 'Sub-task', subtask: true, hierarchyLevel: -1 },
  ]
  const whole = [
    { id: '10075', name: 'Story', subtask: false, hierarchyLevel: 0 },
    { id: '10093', name: 'Program', subtask: false, hierarchyLevel: null },
  ]
  const a = v2World(lacking, { Story: 0, Epic: 1 })
  const b = v2World(whole, {})
  const c = v2World(lacking, {})

  const rediscovered = await issueTypes(a.ctx, { project: 'DEMO', cloud_id: 'c1', levels: true }, newNet(10_000))
  const kept = await issueTypes(b.ctx, { project: 'DEMO', cloud_id: 'c1', levels: true }, newNet(10_000))
  const asked = await issueTypes(c.ctx, { project: 'DEMO', cloud_id: 'c1' }, newNet(10_000))

  expect(rediscovered.source).toBe('jira')
  expect(rediscovered.types.find(t => t.name === 'Epic')!.hierarchyLevel).toBe(1)
  expect(kept).toEqual({ types: whole, source: 'cache' })
  expect(b.mcpCalls).toEqual([])
  expect(asked.source).toBe('cache')
})

test('the issue_types tool prints a level for every type, and says when a level is unknown', async () => {
  const { ctx } = v2World(undefined, { Story: 0, Epic: 1 })

  const out = await issueTypesTool(ctx, { project: 'DEMO', cloud_id: 'c1' }, newNet(10_000))

  expect(out).toBe(
    [
      'Issue types of DEMO (source: jira):',
      '- Story (hierarchy level 0)',
      '- Epic (hierarchy level 1)',
      '- Sub-task (sub-task)',
      '- Program (hierarchy level unknown: the project has no issue of this type)',
    ].join('\n'),
  )
})

test('levelsOf maps the name of each type with a known level, and leaves out a type with a null level or none', () => {
  const levels = levelsOf([
    { id: '1', name: 'Story', subtask: false, hierarchyLevel: 0 },
    { id: '2', name: 'Epic', subtask: false, hierarchyLevel: 1 },
    { id: '3', name: 'Sub-task', subtask: true, hierarchyLevel: -1 },
    { id: '4', name: 'Program', subtask: false, hierarchyLevel: null },
    { id: '5', name: 'Task', subtask: false },
  ])

  expect([...levels]).toEqual([['Story', 0], ['Epic', 1], ['Sub-task', -1]])
})
