import type { On } from 'claude-code'
import { expect, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'

const TOOL = 'mcp__jira-workflow__issue_types'

const METADATA = {
  startAt: 0,
  maxResults: 200,
  total: 3,
  issueTypes: [
    { id: '10075', name: 'Story', subtask: false, hierarchyLevel: 0 },
    { id: '10000', name: 'Epic', subtask: false, hierarchyLevel: 1 },
    { id: '10076', name: 'Sub-task', subtask: true, hierarchyLevel: -1 },
  ],
}

type World = {
  configured?: boolean
  cached?: unknown
  // 'ok' answers METADATA. 'reject' makes every connector call reject.
  connector?: 'ok' | 'reject'
}

type Outcome = { result: { type: string; text: string }[]; isError?: true }

// Boots the plugin through the engine. The fakes sit beneath the plugin, so the real
// hooks, the real static scan of the module, and the real result shapes all run.
const boot = async ($: Engine, on: On, world: World) => {
  const seen = {
    process: [] as (readonly string[])[],
    mcp: [] as { tool: string; args: unknown }[],
    sleeps: [] as number[],
    registered: [] as { name: string; isDeferred?: boolean; inputSchema?: Record<string, unknown> }[],
  }
  const done = (stdout = '', exitCode = 0) => ({
    value: { exitCode, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false },
  })

  on('process.run', (_, e) => {
    seen.process.push(e.argv)
    const [cmd, a, b, c] = e.argv
    if (cmd === 'test') return done('', world.configured === false ? 1 : 0)
    if (a?.endsWith('jw-config.sh') && b === 'root') return done('/work\n')
    if (a?.endsWith('jw-cache.sh') && b === 'issue-types' && c === 'get')
      return world.cached === undefined ? done('', 1) : done(JSON.stringify(world.cached))
    if (a?.endsWith('jw-cache.sh') && b === 'issue-types' && c === 'put') return done()
    if (a?.endsWith('jw-cache.sh') && b === 'cloud-id' && c === 'get') return done('c1\n')
    return { deny: `unexpected process call: ${e.argv.join(' ')}` }
  })
  on('mcp.call', (_, e) => {
    seen.mcp.push({ tool: e.tool, args: e.args })
    if (world.connector === 'reject') return { deny: 'connector gone' }
    return { value: { content: [{ type: 'text', text: JSON.stringify(METADATA) }], isError: false } }
  })
  on('clock.sleep', (_, e) => {
    seen.sleeps.push(e.ms)
    return { value: undefined }
  })
  on('tool.register', (_, e) => {
    seen.registered.push(e)
    return { value: { tool: `mcp__jira-workflow__${e.name}` } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))

  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  return seen
}

const call = async ($: Engine, input: Record<string, unknown> = { project: 'DEMO' }) =>
  (await $.tool.call({ tool: TOOL, ...input } as never)) as unknown as Outcome

test('the tool registers on session.start with isDeferred false', async ($, on) => {
  const seen = await boot($, on, {})

  const spec = seen.registered.find(s => s.name === 'issue_types')
  expect(spec).toBeDefined()
  expect(spec?.isDeferred).toBe(false)
  expect(spec?.inputSchema).toMatchObject({ type: 'object', required: ['project'] })
})

test('the issue_types tool returns one text block that names every type', async ($, on) => {
  await boot($, on, { configured: true, connector: 'ok' })

  const out = await call($, { project: 'DEMO', cloud_id: 'c1' })

  expect(out.isError).toBeUndefined()
  expect(out.result.length).toBe(1)
  expect(out.result[0]?.type).toBe('text')
  for (const name of ['Story', 'Epic', 'Sub-task']) expect(out.result[0]?.text).toContain(name)
})

test('a connector failure becomes an isError result and puts nothing', async ($, on) => {
  const seen = await boot($, on, { configured: true, connector: 'reject' })

  const out = await call($, { project: 'DEMO', cloud_id: 'c1' })

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toMatch(/^unavailable: /)
  expect(seen.process.some(argv => argv.includes('put'))).toBe(false)
})

test('a tool call gets a fresh pace of TOOL_PACE_MS', async ($, on) => {
  const seen = await boot($, on, { configured: true, connector: 'reject' })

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
  expect(seen.process.some(argv => argv.includes('put'))).toBe(false)
})

test('a tool call without a project returns an isError result', async ($, on) => {
  await boot($, on, { configured: true, connector: 'ok' })

  const out = await call($, {})

  expect(out.isError).toBe(true)
  expect(out.result[0]?.text).toContain('project')
})
