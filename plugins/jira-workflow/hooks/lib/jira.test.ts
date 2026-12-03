import { expect, test } from 'claude-code/testing'
import { fakeCtx } from './fake-ctx'
import { CONNECTORS, ConnectorError, jira, newNet } from './jira'

type Step = { text: string; isError?: boolean } | Error

const V2 = 'claude.ai Atlassian MCP'
const V1 = 'claude.ai Atlassian'
const absent = (server: string) => new Error(`$.mcp.call: no connected MCP tool "getJiraIssue" on a server named "${server}"`)

const POINTER_TEXT =
  'Error: result (86,827 characters) exceeds maximum allowed tokens. Output has been saved to /tmp/r/tool-results/a.txt. Format: JSON with schema: {issues: …}'

// A fake `$` whose mcp.call plays the steps in order and repeats the last one.
const world = (steps: Step[], files: Record<string, string | Error> = {}) => {
  const calls: { server: string; tool: string; args: unknown }[] = []
  const slept: number[] = []
  const reads: string[] = []
  const ctx = fakeCtx({
    mcp: {
      call: async (server: string, tool: string, args: unknown) => {
        calls.push({ server, tool, args })
        const step = steps[Math.min(calls.length - 1, steps.length - 1)]!
        if (step instanceof Error) throw step
        return { content: [{ type: 'text', text: step.text }], isError: step.isError ?? false }
      },
    },
    fs: {
      read: async (path: string) => {
        reads.push(path)
        const file = files[path]
        if (file === undefined) throw new Error(`ENOENT ${path}`)
        if (file instanceof Error) throw file
        return file
      },
    },
    clock: {
      sleep: async (ms: number) => {
        slept.push(ms)
      },
    },
  })
  return { ctx, calls, slept, reads }
}

const caught = async (run: Promise<unknown>) => {
  const error = await run.then(
    () => undefined,
    (e: unknown) => e,
  )
  expect(error).toBeInstanceOf(ConnectorError)
  return error as ConnectorError
}

test('an inline reply returns its text and parsed JSON, viaFile false', async () => {
  const { ctx, calls } = world([{ text: '{"issues":{"totalCount":108}}' }])

  const reply = await jira(ctx, 'searchJiraIssuesUsingJql', { cloudId: 'c' }, newNet(10_000))

  expect(reply).toEqual({ text: '{"issues":{"totalCount":108}}', json: { issues: { totalCount: 108 } }, viaFile: false })
  expect(calls).toEqual([{ server: V2, tool: 'searchJiraIssuesUsingJql', args: { cloudId: 'c' } }])
})

test('a pointer reply reads the saved file and returns its JSON, viaFile true', async () => {
  const { ctx, reads } = world([{ text: POINTER_TEXT }], { '/tmp/r/tool-results/a.txt': '{"issues":{"nodes":[1,2]}}' })

  const reply = await jira(ctx, 'searchJiraIssuesUsingJql', {}, newNet(10_000))

  expect(reads).toEqual(['/tmp/r/tool-results/a.txt'])
  expect(reply).toEqual({ text: '{"issues":{"nodes":[1,2]}}', json: { issues: { nodes: [1, 2] } }, viaFile: true })
})

test('a persisted-output pointer reads the saved file and returns its JSON, viaFile true', async () => {
  const stub = '<persisted-output>\nOutput too large (50.7KB). Full output saved to: /tmp/r/tool-results/b.txt\n\nPreview (first 2KB):\n{"issues":'
  const { ctx, reads } = world([{ text: stub }], { '/tmp/r/tool-results/b.txt': '{"issues":{"nodes":[3]}}' })

  const reply = await jira(ctx, 'searchJiraIssuesUsingJql', {}, newNet(10_000))

  expect(reads).toEqual(['/tmp/r/tool-results/b.txt'])
  expect(reply).toEqual({ text: '{"issues":{"nodes":[3]}}', json: { issues: { nodes: [3] } }, viaFile: true })
})

test('a page whose description says "saved to /tmp/a.txt" is not followed', async () => {
  // The description quotes the whole pointer sentence, so only the anchor at the start keeps it out.
  const quoted = POINTER_TEXT.replace('86,827', '9')
  const page = `{"issues":{"nodes":[{"description":"${quoted}"}]}}`
  const { ctx, reads } = world([{ text: page }])

  const reply = await jira(ctx, 'searchJiraIssuesUsingJql', {}, newNet(10_000))

  expect(reads).toEqual([])
  expect(reply.viaFile).toBe(false)
  expect(reply.text).toBe(page)
})

test('a rejecting call retries 3 times, then throws ConnectorError unavailable', async () => {
  const { ctx, calls, slept } = world([new Error('connector gone')])

  const error = await caught(jira(ctx, 'getJiraIssue', {}, newNet(10_000)))

  expect(error.reason).toBe('unavailable')
  expect(calls.length).toBe(4)
  expect(slept).toEqual([2000, 2000, 2000])
  expect(error.message).toContain('connector gone')
  expect(error.message).toContain('ANTHROPIC_API_KEY')
})

test('retries stop when the pace is spent', async () => {
  const { ctx, calls, slept } = world([new Error('connector gone')])
  const net = newNet(3000, { retries: 3, pauseMs: 2000 })

  const error = await caught(jira(ctx, 'getJiraIssue', {}, net))

  expect(error.reason).toBe('unavailable')
  expect(error.message).toContain('retry budget')
  expect(error.message).toContain('connector gone')
  expect(calls.length).toBe(2)
  expect(slept).toEqual([2000])
  expect(net.pace.leftMs).toBe(1000)
})

test('two calls share one pace', async () => {
  const { ctx, slept } = world([new Error('x'), { text: '{}' }])
  const net = newNet(10_000)

  await jira(ctx, 'getJiraIssue', {}, net)
  expect(net.pace.leftMs).toBe(8000)

  // The pace is the same object, so the second call starts from what the first left.
  const second = world([new Error('x'), new Error('x'), { text: '{}' }])
  await jira(second.ctx, 'getJiraIssue', {}, net)
  expect(net.pace.leftMs).toBe(4000)
  expect(slept).toEqual([2000])
  expect(second.slept).toEqual([2000, 2000])
})

test('an isError reply retries and then throws ConnectorError tool_error', async () => {
  const { ctx, calls } = world([{ text: 'Forbidden: no access to project DEMO', isError: true }])

  const error = await caught(jira(ctx, 'getJiraIssue', {}, newNet(10_000)))

  expect(error.reason).toBe('tool_error')
  expect(error.message).toContain('Forbidden: no access to project DEMO')
  expect(calls.length).toBe(4)
})

test('a call that fails once and then succeeds returns the reply', async () => {
  const { ctx, calls, slept } = world([new Error('blip'), { text: '{"ok":true}' }])

  const reply = await jira(ctx, 'getJiraIssue', {}, newNet(10_000))

  expect(reply.json).toEqual({ ok: true })
  expect(calls.length).toBe(2)
  expect(slept).toEqual([2000])
})

test('an unreadable pointer file throws ConnectorError file_unreadable and does not retry', async () => {
  const { ctx, calls } = world([{ text: POINTER_TEXT }], {})

  const error = await caught(jira(ctx, 'searchJiraIssuesUsingJql', {}, newNet(10_000)))

  expect(error.reason).toBe('file_unreadable')
  expect(error.message).toContain('/tmp/r/tool-results/a.txt')
  expect(calls.length).toBe(1)
})

test('a reply that is not JSON returns json undefined', async () => {
  const { ctx } = world([{ text: 'plain words, not JSON' }])

  const reply = await jira(ctx, 'getJiraIssue', {}, newNet(10_000))

  expect(reply).toEqual({ text: 'plain words, not JSON', json: undefined, viaFile: false })
})

test('the text blocks of a reply are joined and other blocks are ignored', async () => {
  const ctx = fakeCtx({
    mcp: {
      call: async () => ({
        content: [
          { type: 'text', text: '{"a":' },
          { type: 'image', data: 'xx' },
          { type: 'text', text: '1}' },
        ],
        isError: false,
      }),
    },
  })

  const reply = await jira(ctx, 'getJiraIssue', {}, newNet(10_000))

  expect(reply.json).toEqual({ a: 1 })
})

// --- the two connectors -------------------------------------------------------------

test('the connectors are tried in this order: the V2 server, then the V1 server', () => {
  expect(CONNECTORS.map(c => c.server)).toEqual([V2, V1])
})

test('a V2 server that is not connected falls through to the V1 server, at once and with the arguments as given', async () => {
  const { ctx, calls, slept } = world([absent(V2), { text: '{"issues":{"nodes":[]}}' }])
  const args = { cloudId: 'c', projectIdOrKey: 'DEMO', maxResults: 200 }

  const reply = await jira(ctx, 'getJiraProjectIssueTypesMetadata', args, newNet(10_000))

  expect(calls.map(c => c.server)).toEqual([V2, V1])
  expect(calls[1]).toEqual({ server: V1, tool: 'getJiraProjectIssueTypesMetadata', args })
  expect(slept).toEqual([])
  expect(reply.json).toEqual({ issues: { nodes: [] } })
})

test('on the V2 server the type listing is an executeRead operation, and its data wrapper is removed from the reply', async () => {
  const { ctx, calls } = world([{ text: '{"data":{"issueTypes":[{"id":"1","name":"Epic"}],"total":1}}' }])

  const reply = await jira(ctx, 'getJiraProjectIssueTypesMetadata', { cloudId: 'c', projectIdOrKey: 'DEMO', maxResults: 200 }, newNet(10_000))

  expect(calls).toEqual([
    {
      server: V2,
      tool: 'executeRead',
      args: { name: 'listJiraProjectIssueTypesMetadata', cloudId: 'c', inputs: { projectIdOrKey: 'DEMO', maxResults: 200 } },
    },
  ])
  expect(reply.json).toEqual({ issueTypes: [{ id: '1', name: 'Epic' }], total: 1 })
  expect(JSON.parse(reply.text)).toEqual(reply.json)
})

test('on the V2 server the site list is unwrapped too, and a search reply is left as it is', async () => {
  const sites = world([{ text: '{"data":{"resources":[{"cloudId":"c1"}]}}' }])
  const search = world([{ text: '{"issues":{"nodes":[],"totalCount":3},"context":{"data":"x"}}' }])

  const a = await jira(sites.ctx, 'getAccessibleAtlassianResources', {}, newNet(10_000))
  const b = await jira(search.ctx, 'searchJiraIssuesUsingJql', { cloudId: 'c' }, newNet(10_000))

  expect(a.json).toEqual({ resources: [{ cloudId: 'c1' }] })
  expect(b.json).toEqual({ issues: { nodes: [], totalCount: 3 }, context: { data: 'x' } })
})

test('on the V2 server getJiraIssue names its fields as keys, and a read with no fields is left as it is', async () => {
  const withFields = world([{ text: '{}' }])
  const without = world([{ text: '{}' }])

  await jira(withFields.ctx, 'getJiraIssue', { cloudId: 'c', issueIdOrKey: 'DEMO-1', fields: ['summary'] }, newNet(10_000))
  await jira(without.ctx, 'getJiraIssue', { cloudId: 'c', issueIdOrKey: 'DEMO-1' }, newNet(10_000))

  expect(withFields.calls[0]!.args).toEqual({ cloudId: 'c', issueIdOrKey: 'DEMO-1', fields: ['summary'], fieldsByKeys: true })
  expect(without.calls[0]!.args).toEqual({ cloudId: 'c', issueIdOrKey: 'DEMO-1' })
})

test('with no connector connected the error names both servers and says what to check', async () => {
  const { ctx } = world([absent(V2), absent(V1)])

  const error = await caught(jira(ctx, 'getJiraIssue', {}, newNet(10_000, { retries: 0 })))

  expect(error.reason).toBe('unavailable')
  expect(error.message).toContain(`"${V2}"`)
  expect(error.message).toContain(`"${V1}"`)
  expect(error.message).toContain('ANTHROPIC_API_KEY')
})

test('a failure of a connected server is not a missing server: it does not fall through to the next one', async () => {
  const { ctx, calls } = world([new Error('rate limited')])

  const error = await caught(jira(ctx, 'getJiraIssue', {}, newNet(10_000, { retries: 0 })))

  expect(calls.map(c => c.server)).toEqual([V2])
  expect(error.message).toContain('rate limited')
  expect(error.message).toContain(V2)
})
