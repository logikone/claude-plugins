import { expect, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import { boot, READ, READ_V2 } from './engine-world'
import { UNVERIFIED_READ, WIDE_READ_WARNING } from './guard'

type Out = { deny?: string; isError?: true; result?: unknown; content?: unknown }

const read = async ($: Engine, extra: Record<string, unknown> = {}, tool = READ) =>
  (await $.tool.call({ tool, cloudId: 'c1', issueIdOrKey: 'DEMO-1', ...extra } as never)) as unknown as Out

const blocks = (text: string) => [{ type: 'text', text }]
const WARNED = [...blocks('issue'), ...blocks(WIDE_READ_WARNING)]

test('the warning names issue_brief and states no size', () => {
  expect(WIDE_READ_WARNING).toContain('issue_brief')
  expect(WIDE_READ_WARNING).not.toMatch(/\bKB\b/i)
})

test('a read with view full gets the warning, on V1', async ($, on) => {
  const seen = await boot($, on, { cached: undefined })
  const out = await read($, { view: 'full' })
  expect(out.result).toEqual(WARNED)
  expect(seen.reached).toEqual([READ])
})

test('a read with fields *all in an array gets the warning, on V1', async ($, on) => {
  await boot($, on)
  expect((await read($, { fields: ['*all'] })).result).toEqual(WARNED)
})

test('a read with the plain string *all gets the warning', async ($, on) => {
  await boot($, on)
  expect((await read($, { fields: '*all' })).result).toEqual(WARNED)
})

test('a wide read on V2 gets the warning', async ($, on) => {
  const seen = await boot($, on, { dialect: 'v2' })
  expect((await read($, { view: 'full' }, READ_V2)).result).toEqual(WARNED)
  expect((await read($, { fields: ['*all'] }, READ_V2)).result).toEqual(WARNED)
  expect(seen.reached).toEqual([READ_V2, READ_V2])
})

test('a read with view evidence gets the warning, on V1 and V2', async ($, on) => {
  const seen = await boot($, on, { dialect: 'v2' })
  expect((await read($, { view: 'evidence' }, READ_V2)).result).toEqual(WARNED)
  expect(seen.reached).toEqual([READ_V2])
})

test('a narrow read passes unchanged', async ($, on) => {
  await boot($, on)
  const plain = blocks('issue')
  expect((await read($)).result).toEqual(plain)
  expect((await read($, { view: 'compact' })).result).toEqual(plain)
  expect((await read($, { fields: ['summary', 'status'] })).result).toEqual(plain)
})

test('the match is exact: other forms of *all pass unchanged', async ($, on) => {
  await boot($, on)
  const plain = blocks('issue')
  expect((await read($, { fields: ['*ALL'] })).result).toEqual(plain)
  expect((await read($, { fields: ['summary,*all'] })).result).toEqual(plain)
  expect((await read($, { fields: ' *all' })).result).toEqual(plain)
})

test('a wide read in a repo with no .jira-workflow.json passes unchanged, with no Jira call', async ($, on) => {
  const seen = await boot($, on, { configured: false })
  const out = await read($, { view: 'full' })
  expect(out.result).toEqual(blocks('issue'))
  expect(seen.mcp).toEqual([])
  expect(seen.toasts).toEqual([])
})

test('a failed wide read runs once and keeps its error with no warning', async ($, on) => {
  const seen = await boot($, on, { readFails: true })
  const out = await read($, { view: 'full' })
  expect(out.isError).toBe(true)
  expect(JSON.stringify(out)).not.toContain('issue_brief')
  expect(seen.reached).toEqual([READ])
})

test('a fault in the read warning lets the call pass unchanged, with a toast', async ($, on) => {
  const seen = await boot($, on, { rootExit: 2 })
  const out = await read($, { view: 'full' })
  expect(out.result).toEqual(blocks('issue'))
  expect(out.deny).toBeUndefined()
  expect(seen.reached).toEqual([READ])
  expect(seen.toasts).toEqual([UNVERIFIED_READ])
})
