import { expect, test } from 'claude-code/testing'
import { fakeCtx, fakeProcess, ran, scriptArgv } from './fake-ctx'
import { ConnectorError, newNet } from './jira'
import { discoverIssueTypes, issueTypes } from './issue-types'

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
    if (argv[3] !== 'issue-types' && argv[2] !== 'issue-types') return undefined
    if (argv.includes('get')) return cached === undefined ? ran('', 1) : ran(JSON.stringify(cached))
    if (argv.includes('put')) return ran()
    return undefined
  })
  const mcpCalls: { tool: string; args: unknown }[] = []
  const ctx = fakeCtx({
    process,
    mcp: {
      call: async (_server: string, tool: string, args: unknown) => {
        mcpCalls.push({ tool, args })
        if (reply instanceof Error) throw reply
        return { content: [{ type: 'text', text: JSON.stringify(reply) }], isError: false }
      },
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
  expect(puts(calls)).toEqual([scriptArgv('jw-cache.sh', 'issue-types', 'put', 'DEMO', JSON.stringify(STORED))])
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
