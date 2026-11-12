import { expect, test } from 'claude-code/testing'
import { only } from './connector-world'
import type { Dialect } from './connector-world'
import { fakeCtx, fakeProcess, ran } from './fake-ctx'
import {
  pages120,
  paginateCursorRepeat,
  paginateDone,
  paginateMore,
  paginateMoreState,
  prepareMissingFile,
  prepareOk,
  queriesApplies,
  queriesNotApplicable,
  queriesProbe,
  queriesProbeNone,
} from './fixtures'
import { newNet } from './jira'
import { reviewFetch } from './review-fetch'
import type { Status } from './review-fetch'
import type { Run } from './script'

// Every reply of jw-review.sh comes from fixtures.ts, which the recorder wrote from the
// real script. The Jira side is faked here: the counts, the pages, and the failures.

type PlanLine = { name: string; kind: string; jql: string; fields: string[]; maxResults: number; save: string }
const lines = (run: Run): PlanLine[] =>
  run.stdout
    .split('\n')
    .filter(l => l !== '')
    .map(l => JSON.parse(l))
const PLAN = lines(queriesApplies)
const PROBE_PLAN = lines(queriesProbe)
const planLine = (name: string, kind: 'count' | 'pages') => PLAN.find(l => l.name === name && l.kind === kind)!
const nameOfJql = (jql: unknown) => [...PLAN, ...PROBE_PLAN].find(l => l.jql === jql)!.name

const CURSOR = (JSON.parse(paginateMore.stdout) as { cursor: string }).cursor
const EMPTY_PAGE = '{"issues":{"nodes":[],"pageInfo":{"hasNextPage":false}}}'
const TYPES_REPLY = '{"issueTypes":[{"id":"1","name":"Epic","subtask":false,"hierarchyLevel":1}],"total":1}'
const POINTER = (path: string) =>
  `Error: result (86,827 characters) exceeds maximum allowed tokens. Output has been saved to ${path}. Format: JSON`

type Opts = {
  queries?: Run
  // The reply of `queries --probe-from`. Default: no probe is needed.
  probe?: Run
  counts?: Record<string, number | string>
  paginate?: Record<string, Run[]>
  prepare?: Run
  pages?: Record<string, string[]>
  files?: Record<string, string>
  // The reply of getJiraProjectIssueTypesMetadata. Default: one Epic.
  types?: string
  // The connected connector. Default v1. The v2 server lists Epic, Story, and Program with no level, and a probe finds `levels`.
  dialect?: Dialect
  levels?: Record<string, number>
  // Make the connector reject this call. `n` counts the calls so far, from 1.
  fail?: (tool: string, args: Record<string, unknown>, n: number) => boolean
}

const world = (o: Opts = {}) => {
  const seen = {
    mcp: [] as { tool: string; args: Record<string, unknown> }[],
    written: {} as Record<string, string>,
    writes: [] as string[],
    sleeps: [] as number[],
  }
  // The files that exist. paginate keeps its cursors in a state file, so the fake adds
  // each cursor that it prints, as the script does. The layout of the file comes from the
  // recording of the real script, so a change of that layout reaches these tests.
  const layout = JSON.parse(paginateMoreState) as { cursors: string[] }
  const files: Record<string, string> = { ...o.files }
  const queue = <T>(table: Record<string, T[]> | undefined, name: string, fallback: T): T => {
    const list = table?.[name]
    if (list === undefined || list.length === 0) return fallback
    return list.length > 1 ? list.shift()! : list[0]!
  }
  const { process, calls } = fakeProcess(argv => {
    if (argv[0] === 'mktemp') return ran('/work\n')
    const [, script, sub] = argv
    if (script?.endsWith('jw-review.sh') !== true) return undefined
    if (sub === 'queries') return argv[3] === '--probe-from' ? (o.probe ?? queriesProbeNone) : (o.queries ?? queriesApplies)
    if (sub === 'pages') return pages120
    if (sub === 'prepare') return o.prepare ?? prepareOk
    if (sub === 'paginate') {
      const state = argv[argv.indexOf('--state') + 1]!
      const name = state.replace(/^.*\//, '').replace(/\.state$/, '')
      const reply = queue(o.paginate, name, paginateDone)
      const cursor = (JSON.parse(reply.stdout) as { cursor?: unknown }).cursor
      if (reply.exitCode === 0 && typeof cursor === 'string') {
        const before = JSON.parse(files[state] ?? JSON.stringify({ ...layout, cursors: [] })) as { cursors: string[] }
        files[state] = JSON.stringify({ ...layout, cursors: [...before.cursors, cursor] })
      }
      return reply
    }
    return undefined
  })
  const text = (value: string) => ({ content: [{ type: 'text', text: value }], isError: false })
  const ctx = fakeCtx({
    process,
    mcp: {
      call: only(o.dialect ?? 'v1', async (_server: string, tool: string, args: Record<string, unknown>) => {
        seen.mcp.push({ tool, args })
        if (o.fail?.(tool, args, seen.mcp.length) === true) throw new Error('connector gone')
        if (tool === 'getJiraProjectIssueTypesMetadata') return text(o.types ?? TYPES_REPLY)
        if (tool === 'executeRead') {
          const listing = [
            { id: '1', name: 'Epic', subtask: false },
            { id: '2', name: 'Story', subtask: false },
            { id: '3', name: 'Program', subtask: false },
          ]
          return text(JSON.stringify({ data: { issueTypes: listing, total: 3 } }))
        }
        const probed = /^project = "DEMO" AND issuetype = "([^"]+)" ORDER BY key ASC$/.exec(String(args.jql))?.[1]
        if (probed !== undefined) {
          const level = o.levels?.[probed]
          const nodes = level === undefined ? [] : [{ key: 'DEMO-1', fields: { issuetype: { name: probed, hierarchyLevel: level } } }]
          return text(JSON.stringify({ issues: { nodes } }))
        }
        const name = nameOfJql(args.jql)
        if (args.searchResultMode === 'count') {
          const n = o.counts?.[name] ?? 3
          return text(typeof n === 'number' ? `{"issues":{"totalCount":${n},"nodes":[]}}` : n)
        }
        return text(queue(o.pages, name, EMPTY_PAGE))
      }),
    },
    fs: {
      read: async (path: string) => {
        const file = files[path]
        if (file === undefined) throw new Error(`ENOENT ${path}`)
        return file
      },
      write: async (path: string, content: string) => {
        seen.written[path] = content
        seen.writes.push(path)
        files[path] = content
      },
    },
    clock: {
      sleep: async (ms: number) => {
        seen.sleeps.push(ms)
      },
    },
  })
  return { ctx, seen, calls }
}

const input = { project: 'DEMO', cloud_id: 'c1' }
const isCount = (c: { args: Record<string, unknown> }) => c.args.searchResultMode === 'count'
const isPage = (c: { tool: string; args: Record<string, unknown> }) =>
  c.tool === 'searchJiraIssuesUsingJql' && !isCount(c)
const argvOf = (calls: (readonly string[])[], sub: string) => calls.filter(a => a[2] === sub)

test('applies false from queries returns { ok: true, applies: false } and fetches no page', async () => {
  const { ctx, seen, calls } = world({ queries: queriesNotApplicable })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toEqual({ ok: true, applies: false })
  expect(seen.mcp.map(c => c.tool)).toEqual(['getJiraProjectIssueTypesMetadata'])
  expect(argvOf(calls, 'prepare')).toEqual([])
})

test('every count call comes before the first page call', async () => {
  const { ctx, seen } = world()

  await reviewFetch(ctx, input, newNet(10_000))

  const firstPage = seen.mcp.findIndex(isPage)
  const lastCount = seen.mcp.map(isCount).lastIndexOf(true)
  expect(seen.mcp.filter(isCount).length).toBe(3)
  expect(firstPage).toBeGreaterThan(lastCount)
  const count = seen.mcp.find(isCount)!
  expect(count.args).toEqual({
    cloudId: 'c1',
    jql: planLine('containers', 'count').jql,
    fields: planLine('containers', 'count').fields,
    maxResults: 50,
    searchResultMode: 'count',
  })
})

test('a count of 120 fetches pages with nextPageToken from the paginate cursor, and the first page call carries no token', async () => {
  const { ctx, seen } = world({
    counts: { containers: 120, children: 0, 'recent-closed': 0 },
    paginate: { containers: [paginateMore, paginateMore, paginateDone] },
  })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status.ok).toBe(true)
  const pages = seen.mcp.filter(isPage)
  expect(pages.length).toBe(3)
  expect(pages.map(p => p.args.nextPageToken)).toEqual([undefined, CURSOR, CURSOR])
  expect(pages[0]!.args).toEqual({
    cloudId: 'c1',
    jql: planLine('containers', 'pages').jql,
    fields: planLine('containers', 'pages').fields,
    maxResults: 50,
  })
})

test('an inline page and a pointer page both end up as files in the work directory with the same content', async () => {
  const inline = '{"issues":{"nodes":[],"pageInfo":{"hasNextPage":true,"endCursor":"x"}},"n":1}'
  const saved = '{"issues":{"nodes":[],"pageInfo":{"hasNextPage":false}},"n":2}'
  const { ctx, seen } = world({
    counts: { containers: 120, children: 0, 'recent-closed': 0 },
    paginate: { containers: [paginateMore, paginateDone] },
    pages: { containers: [inline, POINTER('/tmp/r/tool-results/a.txt')] },
    files: { '/tmp/r/tool-results/a.txt': saved },
  })

  await reviewFetch(ctx, input, newNet(10_000))

  expect(seen.written['/work/containers-1.json']).toBe(inline)
  expect(seen.written['/work/containers-2.json']).toBe(saved)
})

test('a count of 0 writes the constant empty page, runs paginate on it, and fetches no page', async () => {
  const { ctx, seen, calls } = world({ counts: { containers: 0, children: 0, 'recent-closed': 0 } })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status.ok).toBe(true)
  expect(seen.mcp.filter(isPage)).toEqual([])
  expect(seen.written['/work/containers-1.json']).toBe(EMPTY_PAGE)
  const first = argvOf(calls, 'paginate')[0]!
  expect(first).toContain('/work/containers-1.json')
  expect(first[first.indexOf('--expect-count') + 1]).toBe('0')
})

test('paginate exit 3 cursor_repeat returns ok false with that reason, the query, the saved pages, the counts, and the workdir', async () => {
  const { ctx } = world({
    counts: { containers: 120, children: 7, 'recent-closed': 2 },
    paginate: { containers: [paginateCursorRepeat] },
  })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toEqual({
    ok: false,
    query: 'containers',
    reason: 'cursor_repeat',
    complete: [],
    counts: { containers: 120, children: 7, 'recent-closed': 2 },
    saved: [{ query: 'containers', page: 1, path: '/work/containers-1.json' }],
    workdir: '/work',
  })
})

test('prepare exit 2 returns ok false with its message as the reason', async () => {
  const { ctx } = world({ prepare: prepareMissingFile })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: false, query: 'prepare', reason: prepareMissingFile.stderr.trim() })
})

test('a connector failure mid-query returns ok false with a reason that starts "connector:", never a success', async () => {
  const { ctx } = world({
    counts: { containers: 120, children: 0, 'recent-closed': 0 },
    paginate: { containers: [paginateMore, paginateDone] },
    // The second page call and every retry of it reject.
    fail: (tool, args) => tool === 'searchJiraIssuesUsingJql' && args.nextPageToken === CURSOR,
  })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status.ok).toBe(false)
  expect(status).toMatchObject({ query: 'containers', saved: [{ query: 'containers', page: 1 }] })
  expect((status as { reason: string }).reason).toMatch(/^connector: /)
})

test('a spent pace ends the fetch with ok false', async () => {
  const { ctx, seen } = world({
    counts: { containers: 120, children: 0, 'recent-closed': 0 },
    paginate: { containers: [paginateMore, paginateDone] },
    fail: (tool, args) => tool === 'searchJiraIssuesUsingJql' && args.nextPageToken === CURSOR,
  })

  const status = await reviewFetch(ctx, input, newNet(3000))

  expect(status).toMatchObject({
    ok: false,
    query: 'containers',
    saved: [{ query: 'containers', page: 1, path: '/work/containers-1.json' }],
    workdir: '/work',
  })
  expect((status as { reason: string }).reason).toMatch(/^connector: unavailable/)
  expect((status as { reason: string }).reason).toContain('retry budget')
  expect(seen.sleeps).toEqual([2000])
})

test('a missing connector fails the types call loudly and runs nothing after it', async () => {
  const { ctx, calls } = world({ fail: tool => tool === 'getJiraProjectIssueTypesMetadata' })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: false, query: 'types', saved: [], counts: {} })
  expect((status as { reason: string }).reason).toMatch(/^connector: unavailable/)
  expect(argvOf(calls, 'queries')).toEqual([])
})

test('a count reply without totalCount stops the fetch and never counts as 0', async () => {
  const { ctx, seen } = world({ counts: { containers: '{"issues":{"nodes":[]}}' } })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: false, query: 'containers' })
  expect((status as { reason: string }).reason).toContain('totalCount')
  expect(seen.mcp.filter(isPage)).toEqual([])
})

test('a failing queries script returns ok false with its message', async () => {
  const { ctx } = world({ queries: ran('', 2, 'jw-review.sh: cannot read types.json\n') })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: false, query: 'plan' })
  expect((status as { reason: string }).reason).toContain('cannot read types.json')
})

test('an empty types reply returns ok false, and the review never reads it as nothing to review', async () => {
  const { ctx, calls } = world({ types: '{"issueTypes":[],"total":0}' })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: false, query: 'types' })
  expect((status as { reason: string }).reason).toContain('no issueTypes')
  expect(argvOf(calls, 'queries')).toEqual([])
})

test('a types reply that holds fewer types than its total returns ok false', async () => {
  const { ctx, calls } = world({
    types: '{"issueTypes":[{"id":"1","name":"Epic","subtask":false,"hierarchyLevel":1}],"total":12}',
  })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: false, query: 'types' })
  expect((status as { reason: string }).reason).toContain('1 of 12')
  expect(argvOf(calls, 'queries')).toEqual([])
})

test('success returns the four counts and complete names, with recent-closed hyphenated in complete and recent_closed underscored in counts', async () => {
  const { ctx, seen } = world({ counts: { containers: 3, children: 5, 'recent-closed': 2 } })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toEqual({
    ok: true,
    input: '/work/prepared.json',
    counts: { containers: 3, children: 5, recent_closed: 2, probe: 0 },
    complete: ['containers', 'children', 'recent-closed'],
  })
  expect(seen.written['/work/prepared.json']).toBe(prepareOk.stdout)
})

test('the run writes the types to types.json and runs queries with --project', async () => {
  const { ctx, seen, calls } = world()

  await reviewFetch(ctx, input, newNet(10_000))

  expect(JSON.parse(seen.written['/work/types.json']!)).toEqual({ issueTypes: [{ id: '1', name: 'Epic', subtask: false, hierarchyLevel: 1 }] })
  expect(seen.mcp[0]).toEqual({
    tool: 'getJiraProjectIssueTypesMetadata',
    args: { cloudId: 'c1', projectIdOrKey: 'DEMO', maxResults: 200 },
  })
  const queries = argvOf(calls, 'queries')[0]!
  expect(queries.slice(2)).toEqual(['queries', '--types', '/work/types.json', '--project', 'DEMO'])
})

test('on the V2 connector types.json holds the probed levels, and leaves out a type that the project holds no issue of', async () => {
  const { ctx, seen, calls } = world({ dialect: 'v2', levels: { Epic: 1, Story: 0 } })

  await reviewFetch(ctx, input, newNet(10_000))

  expect(JSON.parse(seen.written['/work/types.json']!)).toEqual({
    issueTypes: [
      { id: '1', name: 'Epic', subtask: false, hierarchyLevel: 1 },
      { id: '2', name: 'Story', subtask: false, hierarchyLevel: 0 },
    ],
  })
  expect(argvOf(calls, 'queries')[0]!.slice(2)).toEqual(['queries', '--types', '/work/types.json', '--project', 'DEMO'])
})

test('prepare gets every saved page of each query as its own flag', async () => {
  const { ctx, calls } = world({
    counts: { containers: 120, children: 3, 'recent-closed': 3 },
    paginate: { containers: [paginateMore, paginateMore, paginateDone] },
  })

  await reviewFetch(ctx, input, newNet(10_000))

  const prepare = argvOf(calls, 'prepare')[0]!.slice(2)
  expect(prepare).toEqual([
    'prepare',
    '--types', '/work/types.json',
    '--containers', '/work/containers-1.json',
    '--containers', '/work/containers-2.json',
    '--containers', '/work/containers-3.json',
    '--children', '/work/children-1.json',
    '--recent-closed', '/work/recent-closed-1.json',
  ])
})

// --- the probe -----------------------------------------------------------------------

const FAILURE = (over: Partial<Extract<Status, { ok: false }>> = {}): Extract<Status, { ok: false }> => ({
  ok: false,
  query: 'containers',
  reason: 'connector: unavailable: gone',
  complete: [],
  counts: { containers: 3, children: 3, 'recent-closed': 3 },
  saved: [],
  workdir: '/old',
  ...over,
})

test('no probe lines gives probe 0 and one prepare run', async () => {
  const { ctx, calls } = world({ probe: queriesProbeNone })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: true, counts: { probe: 0 } })
  expect(argvOf(calls, 'prepare').length).toBe(1)
  expect(argvOf(calls, 'queries')[1]!.slice(2)).toEqual(['queries', '--probe-from', '/work/prepared.json'])
})

test('probe lines run count and pages like any query, and probe is the sum of their counts', async () => {
  const { ctx, seen } = world({ probe: queriesProbe, counts: { 'probe-1': 15, 'probe-2': 4 } })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: true, counts: { containers: 3, children: 3, recent_closed: 3, probe: 19 } })
  expect((status as { complete: string[] }).complete).toEqual([
    'containers',
    'children',
    'recent-closed',
    'probe-1',
    'probe-2',
  ])
  const probeCount = seen.mcp.find(c => isCount(c) && nameOfJql(c.args.jql) === 'probe-1')!
  expect(probeCount.args).toMatchObject({ fields: ['parent', 'updated', 'status'], searchResultMode: 'count' })
  const probePages = seen.mcp.filter(c => isPage(c) && String(nameOfJql(c.args.jql)).startsWith('probe-'))
  expect(probePages.length).toBe(2)
})

test('the second prepare run gets one --probe flag per saved probe page, and prepared.json is written again', async () => {
  const { ctx, seen, calls } = world({
    probe: queriesProbe,
    counts: { 'probe-1': 120, 'probe-2': 3 },
    paginate: { 'probe-1': [paginateMore, paginateMore, paginateDone] },
  })

  await reviewFetch(ctx, input, newNet(10_000))

  const prepares = argvOf(calls, 'prepare')
  expect(prepares.length).toBe(2)
  expect(prepares[0]!).not.toContain('--probe')
  const probeFlags = prepares[1]!.flatMap((a, i, all) => (a === '--probe' ? [all[i + 1]] : []))
  expect(probeFlags).toEqual([
    '/work/probe-1-1.json',
    '/work/probe-1-2.json',
    '/work/probe-1-3.json',
    '/work/probe-2-1.json',
  ])
  expect(seen.writes.filter(p => p === '/work/prepared.json').length).toBe(2)
})

test('a connector failure during the probe returns ok false', async () => {
  const { ctx } = world({
    probe: queriesProbe,
    fail: (tool, args) => tool === 'searchJiraIssuesUsingJql' && String(args.jql).startsWith('parent in'),
  })

  const status = await reviewFetch(ctx, input, newNet(10_000))

  expect(status).toMatchObject({ ok: false, query: 'probe-1', complete: ['containers', 'children', 'recent-closed'] })
  expect((status as { reason: string }).reason).toMatch(/^connector: /)
})

// --- resume --------------------------------------------------------------------------

test('a previous failure with reason cursor_repeat, no_new_keys, or page_bound is returned unchanged and makes no call', async () => {
  for (const reason of ['cursor_repeat', 'no_new_keys', 'page_bound']) {
    const { ctx, seen, calls } = world()
    const previous = FAILURE({ reason, saved: [{ query: 'containers', page: 1, path: '/old/containers-1.json' }] })

    const status = await reviewFetch(ctx, { ...input, previous }, newNet(10_000))

    expect(status).toEqual(previous)
    expect(seen.mcp).toEqual([])
    expect(calls).toEqual([])
  }
})

test('resume reuses previous.workdir and previous.counts, skips every query in complete, and makes no new count call for a query that has a count', async () => {
  const { ctx, seen, calls } = world()
  const previous = FAILURE({
    query: 'children',
    counts: { containers: 3, children: 3 },
    complete: ['containers'],
    saved: [{ query: 'containers', page: 1, path: '/old/containers-1.json' }],
  })

  const status = await reviewFetch(ctx, { ...input, previous }, newNet(10_000))

  expect(status.ok).toBe(true)
  expect(calls.some(a => a[0] === 'mktemp')).toBe(false)
  expect(seen.written['/old/types.json']).toBeDefined()
  expect(seen.mcp.filter(isCount).map(c => nameOfJql(c.args.jql))).toEqual(['recent-closed'])
  expect(seen.mcp.filter(isPage).map(c => nameOfJql(c.args.jql))).toEqual(['children', 'recent-closed'])
  // The saved pages of the finished query still reach prepare.
  expect(argvOf(calls, 'prepare')[0]).toContain('/old/containers-1.json')
})

test('resume continues the failing query from the last cursor in its state file and numbers new pages after the saved ones', async () => {
  const { ctx, seen, calls } = world({
    files: { '/old/containers.state': paginateMoreState },
    paginate: { containers: [paginateDone] },
  })
  const previous = FAILURE({
    counts: { containers: 120, children: 3, 'recent-closed': 3 },
    saved: [{ query: 'containers', page: 1, path: '/old/containers-1.json' }],
  })

  const status = await reviewFetch(ctx, { ...input, previous }, newNet(10_000))

  expect(status.ok).toBe(true)
  const first = seen.mcp.filter(isPage)[0]!
  expect(nameOfJql(first.args.jql)).toBe('containers')
  expect(first.args.nextPageToken).toBe(CURSOR)
  expect(seen.written['/old/containers-2.json']).toBeDefined()
  expect(seen.written['/old/containers-1.json']).toBeUndefined()
  const prepare = argvOf(calls, 'prepare')[0]!
  expect(prepare).toContain('/old/containers-1.json')
  expect(prepare).toContain('/old/containers-2.json')
})

test('resumed success reports the counts of the failed run', async () => {
  const { ctx, seen } = world()
  const previous = FAILURE({ counts: { containers: 4, children: 6, 'recent-closed': 8 } })

  const status = await reviewFetch(ctx, { ...input, previous }, newNet(10_000))

  expect(status).toMatchObject({ ok: true, counts: { containers: 4, children: 6, recent_closed: 8, probe: 0 } })
  expect(seen.mcp.filter(isCount)).toEqual([])
})

test('a fetch that ended on a spent pace resumes on a fresh pace and completes', async () => {
  let failing = true
  const { ctx, seen } = world({
    counts: { containers: 120, children: 3, 'recent-closed': 3 },
    paginate: { containers: [paginateMore, paginateDone] },
    fail: (tool, args) => failing && tool === 'searchJiraIssuesUsingJql' && args.nextPageToken === CURSOR,
  })

  const first = await reviewFetch(ctx, input, newNet(3000))
  expect(first).toMatchObject({ ok: false, query: 'containers', counts: { containers: 120, children: 3, 'recent-closed': 3 } })

  failing = false
  const second = await reviewFetch(ctx, { ...input, previous: first }, newNet(10_000))

  expect(second).toMatchObject({ ok: true, counts: { containers: 120, children: 3, recent_closed: 3, probe: 0 } })
  const tokens = seen.mcp.filter(isPage).map(c => c.args.nextPageToken)
  expect(tokens).toContain(CURSOR)
  expect(seen.written['/work/containers-2.json']).toBeDefined()
})

test('a previous status that is a success is ignored, and the run starts fresh', async () => {
  const { ctx, calls } = world({ queries: queriesNotApplicable })

  const status = await reviewFetch(ctx, { ...input, previous: { ok: true, applies: false } }, newNet(10_000))

  expect(status).toEqual({ ok: true, applies: false })
  expect(calls.some(a => a[0] === 'mktemp')).toBe(true)
})
