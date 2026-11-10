import { expect, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import { boot, puts } from './engine-world'

const TOOL = 'mcp__jira-workflow__issue_types'

type Outcome = { result: { type: string; text: string }[]; isError?: true }

const call = async ($: Engine, input: Record<string, unknown> = { project: 'DEMO' }) =>
  (await $.tool.call({ tool: TOOL, ...input } as never)) as unknown as Outcome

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
