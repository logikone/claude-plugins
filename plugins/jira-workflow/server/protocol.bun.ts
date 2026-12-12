import { expect, test } from 'bun:test'
import { spawn, spawnSync } from 'node:child_process'
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
const fixture = (name: string) => Bun.file(join(root, 'scripts/tests/fixtures/review-fetch', name + '.json')).json()
const atlassian = 'mcp__codex_apps__atlassian_'
const thread = '00000000-0000-0000-0000-000000000001'
const names = ['issue_types', 'review_fetch', 'similar_issues', 'parent_candidates', 'chain_context', 'superseded_scan', 'issue_brief']

const readEvent = (input: unknown, response: unknown, hookEvent = 'PostToolUse') => ({
  session_id: thread, hook_event_name: hookEvent, tool_name: atlassian + 'getjiraissue',
  tool_input: input, tool_response: response,
})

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
  function event(type: string, hookEvent = 'PreToolUse', response = {}, session = thread, cloudId = 'site') {
    return { session_id: session, hook_event_name: hookEvent, tool_name: atlassian + 'createjiraissue', cwd: dir, tool_response: response,
      tool_input: { projectKey: 'PROJ', cloudId, issueType: type } }
  }
  function hook(input: object) {
    const run = spawnSync(process.execPath, [join(root, 'server/guard.ts')], { cwd: dir, env, encoding: 'utf8', input: JSON.stringify({ cwd: dir, ...input }) })
    expect(run.status).toBe(0)
    return JSON.parse(run.stdout)
  }
  function guard(...args: Parameters<typeof event>) {
    const input = event(...args)
    const hook = spawnSync(process.execPath, [join(root, 'server/guard.ts')], { cwd: dir, env, encoding: 'utf8', input: JSON.stringify(input) })
    expect(hook.status).toBe(0)
    return JSON.parse(hook.stdout)
  }
  async function concurrentCreate(type: string) {
    const hook = Bun.spawn([process.execPath, join(root, 'server/guard.ts')], {
      cwd: dir, env, stdin: new Blob([JSON.stringify(event(type))]), stdout: 'pipe',
    })
    const output = await new Response(hook.stdout).text()
    expect(await hook.exited).toBe(0)
    return JSON.parse(output)
  }
  return { proc, exit, request, call, finish, guard, hook, concurrentCreate }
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

test('all seven operations run from recorded connector data through the stdio bridge', async () => {
  await withServer(async ({ finish, call }, dir) => {
    await writeFile(join(dir, '.jira-workflow.json'), '{"jira_projects":["PROJ"]}')
    const types = await fixture('types')
    const metadata = { ...types, issueTypes: types.issueTypes.map(({ hierarchyLevel, ...type }: any) => type) }
    const containers = await fixture('containers')
    const children = await fixture('children')
    const recent = await fixture('recent')
    const issues = [...containers.issues.nodes, ...children.issues.nodes]
    const host = (tool: string, args: any) => {
      if (tool === atlassian + 'getaccessibleatlassianresources') return { data: { resources: [{ cloudId: 'site' }] } }
      if (tool === atlassian + 'executeread') {
        expect(args.name).toBe('listJiraProjectIssueTypesMetadata')
        expect(args.inputs.projectIdOrKey).toBe('PROJ')
        return { content: [{ type: 'text', text: JSON.stringify({ data: metadata }) }], structuredContent: null, isError: false }
      }
      if (tool === atlassian + 'getjiraissue') {
        expect(args.fieldsByKeys).toBe(true)
        expect(args.view).toBe('full')
        return { data: { ...children.issues.nodes[0], key: args.issueIdOrKey } }
      }
      expect(tool).toBe(atlassian + 'searchjiraissuesusingjql')
      const probe = /AND issuetype = "([^"]+)"/.exec(args.jql)
      if (probe) {
        expect(args.view).toBe('full')
        return { data: { issues: issues.filter(issue => issue.fields.issuetype.name === probe[1]).slice(0, 1), isLast: true } }
      }
      let rows = issues
      if (args.jql.includes('issuetype in (')) rows = containers.issues.nodes
      if (args.jql.includes('issuetype not in (')) rows = children.issues.nodes
      if (args.jql.includes('statusCategory = Done')) rows = recent.issues.nodes
      if (args.jql.startsWith('parent in (')) rows = []
      if (args.searchResultMode === 'count') return { data: { totalCount: rows.length, issues: [] } }
      expect(args.view).toBe('full')
      if (rows.length > 2 && !args.nextPageToken) return { data: { issues: rows.slice(0, 2), isLast: false, nextPageToken: 'second' } }
      return { data: { issues: args.nextPageToken ? rows.slice(2) : rows, isLast: true } }
    }
    const expected: [string, object, string][] = [
      ['issue_types', { project: 'PROJ' }, 'Strategic Initiative'],
      ['similar_issues', { text: 'Summary', scope: 'all' }, 'PROJ-'],
      ['parent_candidates', { key: 'PROJ-10' }, 'PROJ-4'],
      ['chain_context', { key: 'PROJ-10' }, 'PROJ-2'],
      ['chain_context', { key: 'PROJ-99', include_self: true }, 'source: live'],
      ['superseded_scan', { project: 'PROJ' }, 'Mirror PROJ'],
      ['issue_brief', { key: 'PROJ-10' }, 'Raw:'],
    ]
    for (const [name, args, text] of expected) {
      const out = await finish(name, args, host)
      expect(out.content[0].text).toContain(text)
      expect(out.isError).toBeUndefined()
    }
    const brief = await finish('issue_brief', { key: 'PROJ-10' }, host)
    const rawPath = /^Raw: (.+)$/m.exec(brief.content[0].text)?.[1]
    expect(rawPath).toBeString()
    expect(await Bun.file(rawPath!).exists()).toBe(true)
    const failedReview = await finish('review_fetch', { project: 'PROJ' }, (tool, args) =>
      args.searchResultMode === 'count' ? { data: { issues: {} } } : host(tool, args))
    expect(failedReview.isError).toBe(true)
    const previous = JSON.parse(failedReview.content[0].text)
    expect(previous.query).toBe('containers')
    const wrongSite = await call('review_fetch', { project: 'PROJ', cloud_id: 'other', previous })
    expect(wrongSite.isError).toBe(true)
    const wrongProject = await call('review_fetch', { project: 'OTHER', previous })
    expect(wrongProject.isError).toBe(true)
    const failedRetry = await finish('review_fetch', { project: 'PROJ', previous }, (tool, args) =>
      args.searchResultMode === 'count' ? { data: { issues: {} } } : host(tool, args))
    const retry = JSON.parse(failedRetry.content[0].text)
    expect(retry.resume_token).toBeString()
    expect(retry.resume_token).not.toBe(previous.resume_token)
    expect((await call('review_fetch', { project: 'PROJ', previous })).isError).toBe(true)
    const review = await finish('review_fetch', { project: 'PROJ', previous: retry }, host)
    const status = JSON.parse(review.content[0].text)
    expect(status.ok).toBe(true)
    expect(status.counts.containers).toBe(containers.issues.nodes.length)
    expect(status.counts.children).toBe(children.issues.nodes.length)
    expect(JSON.parse(await readFile(status.input, 'utf8'))).toBeObject()
    const bad = await call('review_fetch', { project: 'PROJ', previous: { ok: false, workdir: dir } })
    expect(bad.isError).toBe(true)
    const failCount = (tool: string, args: any) => args.searchResultMode === 'count' ? { data: { issues: {} } } : host(tool, args)
    const newReview = await finish('review_fetch', { project: 'PROJ' }, failCount)
    const trusted = JSON.parse(newReview.content[0].text)
    const modified = await call('review_fetch', { project: 'PROJ', previous: { ...trusted, workdir: dir } })
    expect(modified.content[0].text).toContain('changed')
    expect((await call('review_fetch', { project: 'PROJ', previous: trusted })).isError).toBe(true)
    const blocked = JSON.parse((await finish('review_fetch', { project: 'PROJ' }, failCount)).content[0].text)
    await mkdir(join(blocked.workdir, 'unexpected-directory'))
    const invalid = await call('review_fetch', { project: 'PROJ', previous: blocked })
    expect(invalid.content[0].text).toContain('invalid artifact')
  })
}, 90000)

test('preflight refreshes stale metadata once, denies invalid creates, and fails open offline', async () => {
  await withServer(async ({ request, call, finish, guard, concurrentCreate }, dir) => {
    await writeFile(join(dir, '.jira-workflow.json'), '{"jira_projects":["PROJ"]}')
    const types = await fixture('types')
    const config = { project: 'PROJ', cloud_id: 'site', thread }
    expect(guard('Task').hookSpecificOutput.permissionDecisionReason).toContain('Run issue_types')
    const hostCall = (name: string, args: object, hostThread: string) =>
      request('tools/call', { name, arguments: args, _meta: { threadId: hostThread } })
    expect((await hostCall('session_schedule', { action: 'list', thread }, 'different')).isError).toBe(true)
    const session = process.env.CODEX_THREAD_ID ?? thread
    const schedule = await hostCall('session_schedule', { action: 'list' }, session)
    expect(JSON.parse(schedule.content[0].text)).toEqual([])
    const conflict = await hostCall('issue_types', { ...config, validate_create: 'Task' }, 'different')
    expect(conflict.isError).toBe(true)
    const refresh = await hostCall('issue_types', { project: 'PROJ', cloud_id: 'site', validate_create: 'Task' }, thread)
    const prompt = JSON.parse(refresh.content[0].text)
    expect(prompt.tool).toBe(atlassian + 'executeread')
    const bridge = { token: prompt.token, result: { data: types } }
    const mismatch = await call('chain_context', { bridge })
    expect(mismatch.isError).toBe(true)
    expect((await hostCall('issue_types', { bridge }, 'different')).isError).toBe(true)
    const decision = await hostCall('issue_types', { bridge }, thread)
    expect(JSON.parse(decision.content[0].text).decision).toBe('deny')
    expect((await call('issue_types', { bridge })).isError).toBe(true)
    expect(guard('Task').hookSpecificOutput.permissionDecision).toBe('deny')
    expect(guard('tAsK').hookSpecificOutput.permissionDecisionReason).toContain('Run issue_types')
    expect(guard('sTorY')).toEqual({})
    expect(guard('Story', 'PreToolUse', {}, thread, 'other-site').hookSpecificOutput.permissionDecision).toBe('deny')
    let reads = 0
    const valid = await finish('issue_types', { ...config, validate_create: 'Task' }, () => {
      reads++
      return { data: { issueTypes: [...types.issueTypes, { id: '13', name: 'Task' }] } }
    })
    expect(reads).toBe(1)
    expect(JSON.parse(valid.content[0].text)).toEqual({ decision: 'allow' })
    await writeFile(join(dir, '.jira-workflow.cache.json'), '{}')
    const simultaneous = await Promise.all([concurrentCreate('Task'), concurrentCreate('Task')])
    expect(simultaneous.filter(result => !result.hookSpecificOutput)).toHaveLength(1)
    expect(simultaneous.filter(result => result.hookSpecificOutput?.permissionDecision === 'deny')).toHaveLength(1)
    await finish('issue_types', config, () => ({ data: types }))
    expect(guard('Story')).toEqual({})
    expect(guard('Task', 'PostToolUse', { isError: true }).hookSpecificOutput.additionalContext).toContain('Refresh')
    expect(guard('Story').hookSpecificOutput.permissionDecision).toBe('deny')
    const malformed = await finish('issue_types', { ...config, validate_create: 'Task' }, () => ({ data: {} }))
    expect(malformed.isError).toBe(true)
    expect(guard('Task').hookSpecificOutput.permissionDecision).toBe('deny')
    const offline = await finish('issue_types', { ...config, validate_create: 'Task' }, () => ({
      isError: true, content: [{ type: 'text', text: 'Atlassian connection unavailable' }],
    }))
    expect(JSON.parse(offline.content[0].text).reason).toContain('could not verify')
    expect(guard('Task', 'PreToolUse', {}, 'second-session').hookSpecificOutput.permissionDecision).toBe('deny')
    expect(guard('Task').systemMessage).toContain('could not verify')
    expect(guard('Task').hookSpecificOutput.permissionDecision).toBe('deny')
  })
}, 30000)

test('the Codex read warning adds the hint to a wide successful read and nothing else', async () => {
  await withServer(async ({ hook }, dir) => {
    await writeFile(join(dir, '.jira-workflow.json'), '{"jira_projects":["PROJ"]}')
    const warning = (await import('../hooks/lib/guard')).WIDE_READ_WARNING
    const warned = { hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: warning } }
    const ok = { content: [{ type: 'text', text: 'issue' }], isError: false }
    for (const input of [{ view: 'full' }, { view: 'evidence' }, { fields: ['*all'] }, { fields: '*all' }])
      expect(hook(readEvent(input, ok))).toEqual(warned)
    expect(hook(readEvent({ view: 'full' }, { content: [] }))).toEqual(warned)
    for (const input of [{}, { view: 'compact' }, { fields: ['summary'] }, { fields: ['*ALL'] }])
      expect(hook(readEvent(input, ok))).toEqual({})
    expect(hook(readEvent({ view: 'full' }, { ...ok, isError: true }))).toEqual({})
    for (const response of [null, 'issue', undefined, 7, []])
      expect(hook(readEvent({ view: 'full' }, response as never))).toEqual({})
    expect(hook(readEvent({ view: 'full' }, ok, 'PreToolUse'))).toEqual({})
    expect(hook({ ...readEvent({ view: 'full' }, ok), tool_input: 'bad' })).toEqual({})
    expect(hook({ hook_event_name: 'PostToolUse', tool_name: atlassian + 'getjiraissue' })).toEqual({})
  })
})

test('the Codex read warning does nothing in a repo with no .jira-workflow.json', async () => {
  await withServer(async ({ hook }) => {
    const ok = { content: [{ type: 'text', text: 'issue' }], isError: false }
    expect(hook(readEvent({ view: 'full' }, ok))).toEqual({})
  })
})

test('the Codex read warning never denies when its own code fails', async () => {
  await withServer(async ({ hook }, dir) => {
    await writeFile(join(dir, '.jira-workflow.json'), '{"jira_projects":["PROJ"]}')
    const ok = { content: [{ type: 'text', text: 'issue' }], isError: false }
    // A cwd that is not a directory makes the config check throw.
    const out = hook({ ...readEvent({ view: 'full' }, ok), cwd: join(dir, 'missing', 'nowhere') })
    expect(out.hookSpecificOutput?.permissionDecision).toBeUndefined()
    expect(out).toEqual({})
  })
})
