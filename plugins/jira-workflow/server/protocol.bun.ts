import { expect, test } from 'bun:test'
import { spawn, spawnSync } from 'node:child_process'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
const fixture = (name: string) => Bun.file(join(root, 'scripts/tests/fixtures/review-fetch', name + '.json')).json()
const atlassian = 'mcp__codex_apps__atlassian_'
const names = ['issue_types', 'review_fetch', 'similar_issues', 'parent_candidates', 'chain_context', 'superseded_scan']

async function withServer(run: (api: Awaited<ReturnType<typeof client>>, dir: string) => Promise<void>) {
  const dir = await mkdtemp(join(tmpdir(), 'jira-codex-test-'))
  const server = await client(dir)
  try { await run(server, dir) }
  finally {
    server.proc.stdin.end()
    await server.exit
    await rm(dir, { recursive: true, force: true })
  }
}

async function client(dir: string) {
  const env = { ...process.env, CODEX_HOME: join(dir, '.codex'), JW_SCHEDULE_DATA: join(dir, 'schedule'), TMPDIR: dir }
  const proc = spawn(process.execPath, [join(root, 'server/index.ts')], { env, cwd: dir, stdio: ['pipe', 'pipe', 'inherit'] })
  const exit = new Promise(resolve => proc.once('exit', resolve))
  const lines = createInterface({ input: proc.stdout })[Symbol.asyncIterator]()
  let seq = 0
  async function request(method: string, params = {}) {
    const id = ++seq
    proc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n')
    const frame = await lines.next()
    if (frame.done) throw new Error('The MCP process closed its output')
    const response = JSON.parse(frame.value)
    expect(response.id).toBe(id)
    expect(response.error).toBeUndefined()
    return response.result
  }
  const init = await request('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'test', version: '1' } })
  expect(init.protocolVersion).toBe('2025-06-18')
  proc.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
  const call = (name: string, args: object) => request('tools/call', { name, arguments: args })
  async function finish(name: string, input: object, host: (tool: string, args: any) => unknown) {
    let out = await call(name, input)
    for (let count = 0; count < 40; count++) {
      let page
      try { page = JSON.parse(out.content[0].text) } catch { return out }
      if (page.status !== 'needs_atlassian') return out
      const result = await host(page.tool, page.arguments)
      out = await call(name, { bridge: { token: page.token, result } })
    }
    throw new Error('Too many host reads')
  }
  function guard(type: string, hookEvent = 'PreToolUse', response = {}) {
    const input = { hook_event_name: hookEvent, tool_name: atlassian + 'createjiraissue', cwd: dir, tool_response: response,
      tool_input: { projectKey: 'PROJ', cloudId: 'site', issueType: type } }
    const hook = spawnSync(process.execPath, [join(root, 'server/guard.ts')], { cwd: dir, env, encoding: 'utf8', input: JSON.stringify(input) })
    expect(hook.status).toBe(0)
    return JSON.parse(hook.stdout)
  }
  return { proc, exit, request, call, finish, guard }
}

test('stdio lists the workflow tools and leaves unconfigured repositories alone', async () => {
  await withServer(async ({ request, call, guard }, dir) => {
    const specs = (await request('tools/list')).tools
    for (const name of [...names, 'session_schedule']) expect(specs.map((s: any) => s.name)).toContain(name)
    const jobs = await call('session_schedule', { action: 'list', thread: process.env.CODEX_THREAD_ID ?? '00000000-0000-0000-0000-000000000001' })
    expect(JSON.parse(jobs.content[0].text)).toEqual([])
    const failed = await call('issue_types', { project: 'PROJ' })
    expect(failed.isError).toBe(true)
    expect(failed.content[0].text).toContain('run jira-setup')
    expect(guard('Task')).toEqual({})
    expect(await Bun.file(join(dir, '.jira-workflow.cache.json')).exists()).toBe(false)
  })
})

test('all six operations run from recorded connector data through the stdio bridge', async () => {
  await withServer(async ({ finish, call }, dir) => {
    await writeFile(join(dir, '.jira-workflow.json'), '{"jira_projects":["PROJ"]}')
    const types = await fixture('types')
    const containers = await fixture('containers')
    const children = await fixture('children')
    const recent = await fixture('recent')
    const issues = [...containers.issues.nodes, ...children.issues.nodes]
    const host = (tool: string, args: any) => {
      if (tool === atlassian + 'getaccessibleatlassianresources') return { data: { resources: [{ cloudId: 'site' }] } }
      if (tool === atlassian + 'executeread') {
        expect(args.name).toBe('listJiraProjectIssueTypesMetadata')
        expect(args.inputs.projectIdOrKey).toBe('PROJ')
        return { content: [{ type: 'text', text: JSON.stringify({ data: types }) }] }
      }
      if (tool === atlassian + 'getjiraissue') {
        expect(args.fieldsByKeys).toBe(true)
        return { issues: { nodes: issues.filter(n => n.key === args.issueIdOrKey) } }
      }
      expect(tool).toBe(atlassian + 'searchjiraissuesusingjql')
      let rows = issues
      if (args.jql.includes('issuetype in (')) rows = containers.issues.nodes
      if (args.jql.includes('issuetype not in (')) rows = children.issues.nodes
      if (args.jql.includes('statusCategory = Done')) rows = recent.issues.nodes
      if (args.jql.startsWith('parent in (')) rows = []
      return args.searchResultMode === 'count'
        ? { issues: { totalCount: rows.length } }
        : { issues: { nodes: rows, pageInfo: { hasNextPage: false } } }
    }
    const expected: [string, object, string][] = [
      ['issue_types', { project: 'PROJ' }, 'Strategic Initiative'],
      ['similar_issues', { text: 'Summary', scope: 'all' }, 'PROJ-'],
      ['parent_candidates', { key: 'PROJ-10' }, 'PROJ-4'],
      ['chain_context', { key: 'PROJ-10' }, 'PROJ-2'],
      ['superseded_scan', { project: 'PROJ' }, 'Mirror PROJ'],
    ]
    for (const [name, args, text] of expected) {
      const out = await finish(name, args, host)
      expect(out.content[0].text).toContain(text)
      expect(out.isError).toBeUndefined()
    }
    const failedReview = await finish('review_fetch', { project: 'PROJ' }, (tool, args) =>
      args.searchResultMode === 'count' ? { issues: {} } : host(tool, args))
    expect(failedReview.isError).toBe(true)
    const previous = JSON.parse(failedReview.content[0].text)
    expect(previous.query).toBe('containers')
    const review = await finish('review_fetch', { project: 'PROJ', previous }, host)
    const status = JSON.parse(review.content[0].text)
    expect(status.ok).toBe(true)
    expect(status.counts.containers).toBe(containers.issues.nodes.length)
    expect(status.counts.children).toBe(children.issues.nodes.length)
    expect(JSON.parse(await readFile(status.input, 'utf8'))).toBeObject()
    const bad = await call('review_fetch', { project: 'PROJ', previous: { ok: false, workdir: dir } })
    expect(bad.isError).toBe(true)
  })
}, 60000)

test('preflight refreshes stale metadata once, denies invalid creates, and fails open offline', async () => {
  await withServer(async ({ call, finish, guard }, dir) => {
    await writeFile(join(dir, '.jira-workflow.json'), '{"jira_projects":["PROJ"]}')
    const types = await fixture('types')
    const config = { project: 'PROJ', cloud_id: 'site' }
    const refresh = await call('issue_types', { ...config, validate_create: 'Task' })
    const prompt = JSON.parse(refresh.content[0].text)
    expect(prompt.tool).toBe(atlassian + 'executeread')
    const bridge = { token: prompt.token, result: { data: types } }
    const mismatch = await call('chain_context', { bridge })
    expect(mismatch.isError).toBe(true)
    const decision = await call('issue_types', { bridge })
    expect(JSON.parse(decision.content[0].text).decision).toBe('deny')
    expect((await call('issue_types', { bridge })).isError).toBe(true)
    expect(guard('Task').hookSpecificOutput.permissionDecision).toBe('deny')
    expect(guard('tAsK').systemMessage).toContain('could not verify')
    expect(guard('sTorY')).toEqual({})
    let reads = 0
    const valid = await finish('issue_types', { ...config, validate_create: 'Task' }, () => {
      reads++
      return { data: { issueTypes: [...types.issueTypes, { id: '13', name: 'Task' }] } }
    })
    expect(reads).toBe(1)
    expect(JSON.parse(valid.content[0].text)).toEqual({ decision: 'allow' })
    expect(guard('Task')).toEqual({})
    expect(guard('Task', 'PostToolUse', { isError: true }).hookSpecificOutput.additionalContext).toContain('Refresh')
    expect(guard('Story').systemMessage).toContain('could not verify')
  })
}, 30000)
