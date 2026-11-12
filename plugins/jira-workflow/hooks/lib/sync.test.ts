import { expect, test } from 'claude-code/testing'
import { fakeCtx, fakeProcess, ran } from './fake-ctx'
import { paginateCursorRepeat, paginateDone, paginateMore } from './fixtures'
import { ConnectorError, newNet } from './jira'
import { envOf, memoryFs, rmAnswer } from './memory-world'
import { readMirror, toRecord, writeMirror } from './mirror'
import { syncProject, SyncError } from './sync'

const FIELDS = [
  'summary',
  'status',
  'issuetype',
  'parent',
  'labels',
  'description',
  'created',
  'updated',
  'resolution',
  'resolutiondate',
]
const NOW = Date.parse('2026-11-12T12:00:00.000Z')
const DIR = '/h/.claude/jira-workflow/mirror/c1/DEMO'
const OLD = '2026-10-01T00:00:00.000+0000'
const TYPES = {
  issueTypes: [
    { id: '1', name: 'Story', subtask: false, hierarchyLevel: 0 },
    { id: '2', name: 'Epic', subtask: false, hierarchyLevel: 1 },
  ],
  total: 2,
}

type Node = { key: string; fields: Record<string, unknown> }
const issue = (n: number, updated = OLD, fields: Record<string, unknown> = {}): Node => ({
  key: `DEMO-${n}`,
  fields: {
    summary: `Summary ${n}`,
    status: { name: 'To Do', statusCategory: { key: 'new', name: 'To Do' } },
    issuetype: { name: 'Story', hierarchyLevel: 0 },
    labels: [],
    description: null,
    created: OLD,
    updated,
    ...fields,
  },
})
const numberOf = (n: Node) => Number(n.key.slice(4))

type Opts = {
  server?: Node[]
  /** What every count of exactly `project = "DEMO"` says. */
  total?: number
  paginate?: 'cursor_repeat'
  reject?: boolean
  mktemp?: string
  files?: Record<string, string>
}

const world = (o: Opts = {}) => {
  const server = [...(o.server ?? [])].sort((a, b) => numberOf(a) - numberOf(b))
  const files: Record<string, string> = { ...o.files }
  const seen = { mcp: [] as { tool: string; args: Record<string, unknown> }[] }

  const select = (jql: string): Node[] => {
    const keys = /key in \(([^)]*)\)/.exec(jql)
    if (keys !== null) {
      const wanted = keys[1]!.split(',').map(k => k.trim())
      return server.filter(n => wanted.includes(n.key))
    }
    const since = /updated >= "(\d{4}-\d{2}-\d{2})"/.exec(jql)
    if (since !== null) return server.filter(n => String(n.fields.updated).slice(0, 10) >= since[1]!)
    return server
  }
  const text = (value: unknown) => ({
    content: [{ type: 'text', text: typeof value === 'string' ? value : JSON.stringify(value) }],
    isError: false,
  })

  const { process, calls } = fakeProcess(argv => {
    const [cmd, script, sub] = argv
    if (cmd === 'mktemp') return ran(`${o.mktemp ?? '/var/folders/x/tmp.Ab12Cd'}\n`)
    const rm = rmAnswer(files)(argv)
    if (rm !== undefined) return rm
    if (script?.endsWith('jw-cache.sh') === true && sub === 'issue-types') return argv[3] === 'get' ? ran('', 1) : ran()
    if (script?.endsWith('jw-review.sh') !== true) return undefined
    if (sub === 'pages') return ran(`${Math.ceil(Number(argv[3]) / 50) + 2}\n`)
    if (sub === 'paginate') {
      if (o.paginate === 'cursor_repeat') return paginateCursorRepeat
      const page = JSON.parse(files[argv[argv.length - 1]!]!) as { issues: { pageInfo: { hasNextPage: boolean; endCursor?: string } } }
      const info = page.issues.pageInfo
      if (!info.hasNextPage) return paginateDone
      return { ...paginateMore, stdout: `${JSON.stringify({ ...JSON.parse(paginateMore.stdout), cursor: info.endCursor })}\n` }
    }
    return undefined
  })

  const ctx = fakeCtx({
    process,
    env: envOf({ HOME: '/h' }),
    fs: memoryFs(files),
    clock: { now: async () => NOW, sleep: async () => {} },
    mcp: {
      call: async (_server: string, tool: string, args: Record<string, unknown>) => {
        seen.mcp.push({ tool, args })
        if (o.reject === true) throw new Error('connector gone')
        if (tool === 'getJiraProjectIssueTypesMetadata') return text(TYPES)
        if (tool !== 'searchJiraIssuesUsingJql') throw new Error(`unexpected tool ${tool}`)
        const jql = String(args.jql)
        const matches = select(jql)
        if (args.searchResultMode === 'count') {
          const total = jql === 'project = "DEMO"' && o.total !== undefined ? o.total : matches.length
          return text({ issues: { totalCount: total, nodes: [] } })
        }
        const offset = typeof args.nextPageToken === 'string' ? Number(args.nextPageToken) : 0
        const next = offset + 50
        return text({
          issues: {
            nodes: matches.slice(offset, next),
            pageInfo: next < matches.length ? { hasNextPage: true, endCursor: String(next) } : { hasNextPage: false },
          },
        })
      },
    },
  })
  return { ctx, files, seen, calls }
}

const net = () => newNet(10_000, { retries: 0 })
const isCount = (c: { args: Record<string, unknown> }) => c.args.searchResultMode === 'count'
const searches = (seen: { mcp: { tool: string; args: Record<string, unknown> }[] }) =>
  seen.mcp.filter(c => c.tool === 'searchJiraIssuesUsingJql')
const pageCalls = (seen: { mcp: { tool: string; args: Record<string, unknown> }[] }) => searches(seen).filter(c => !isCount(c))
const mirrorFiles = (files: Record<string, string>) =>
  JSON.stringify(Object.entries(files).filter(([p]) => p.startsWith(DIR)).sort())
const keysOf = async (ctx: ReturnType<typeof world>['ctx']) => (await readMirror(ctx, 'c1', 'DEMO'))!.records.map(r => r.key)
const thrown = async (promise: Promise<unknown>): Promise<unknown> => {
  try {
    await promise
  } catch (error) {
    return error
  }
  throw new Error('expected a throw')
}

/** A mirror that already holds these issues, written as an earlier sync would have. */
const seed = (ctx: ReturnType<typeof world>['ctx'], nodes: Node[], watermark: string | null = '2026-11-10T00:30:00.000+0000') =>
  writeMirror(ctx, 'c1', 'DEMO', nodes.map(n => toRecord(n, 'DEMO', new Map([['Story', 0]]))), {
    now: 1,
    watermark,
    mode: 'full',
    fetched: nodes.length,
  })

test('the first sync counts and lists the whole project, and writes a full mirror', async () => {
  const { ctx, seen } = world({ server: [issue(1), issue(2), issue(3)] })

  const result = await syncProject(ctx, 'c1', 'DEMO', net())

  const listing = 'project = "DEMO" ORDER BY key ASC'
  expect(searches(seen)[0]!.args).toEqual({
    cloudId: 'c1',
    jql: listing,
    fields: FIELDS,
    maxResults: 50,
    searchResultMode: 'count',
  })
  expect(pageCalls(seen)[0]!.args).toEqual({ cloudId: 'c1', jql: listing, fields: FIELDS, maxResults: 50 })
  expect(result.meta.mode).toBe('full')
  expect(result.meta.count).toBe(3)
  expect(result.meta.syncedAt).toBe('2026-11-12T12:00:00.000Z')
  expect([result.added, result.dropped]).toEqual([0, 0])
  expect(await keysOf(ctx)).toEqual(['DEMO-1', 'DEMO-2', 'DEMO-3'])
})

test('the next sync is incremental, replaces a record by key, and adds a new one', async () => {
  const state = world({ server: [issue(1), issue(2, '2026-11-11T09:00:00.000+0000', { summary: 'Renamed' }), issue(3), issue(4, '2026-11-11T10:00:00.000+0000')] })
  await seed(state.ctx, [issue(1), issue(2), issue(3)])

  const result = await syncProject(state.ctx, 'c1', 'DEMO', net())

  expect(pageCalls(state.seen)[0]!.args.jql).toBe('project = "DEMO" AND updated >= "2026-11-08" ORDER BY key ASC')
  expect(result.meta.mode).toBe('incremental')
  expect(result.meta.fetched).toBe(2)
  expect(result.meta.watermark).toBe('2026-11-11T10:00:00.000+0000')
  const records = (await readMirror(state.ctx, 'c1', 'DEMO'))!.records
  expect(records.map(r => [r.key, r.summary])).toEqual([
    ['DEMO-1', 'Summary 1'],
    ['DEMO-2', 'Renamed'],
    ['DEMO-3', 'Summary 3'],
    ['DEMO-4', 'Summary 4'],
  ])
  // Counts agree, so no key listing runs. A listing is a page call with the one field summary.
  expect(pageCalls(state.seen).some(c => JSON.stringify(c.args.fields) === '["summary"]')).toBe(false)
})

test('the window starts two days before the date of the watermark, across a month boundary', async () => {
  const state = world({ server: [issue(1)] })
  await seed(state.ctx, [issue(1)], '2026-03-01T01:00:00.000+0000')

  await syncProject(state.ctx, 'c1', 'DEMO', net())

  expect(pageCalls(state.seen)[0]!.args.jql).toBe('project = "DEMO" AND updated >= "2026-02-27" ORDER BY key ASC')
})

test('a project with fewer issues than the mirror drops the deleted keys', async () => {
  const state = world({ server: [issue(1), issue(3)] })
  await seed(state.ctx, [issue(1), issue(2), issue(3)])

  const result = await syncProject(state.ctx, 'c1', 'DEMO', net())

  expect([result.added, result.dropped]).toEqual([0, 1])
  expect(result.meta.count).toBe(2)
  expect(await keysOf(state.ctx)).toEqual(['DEMO-1', 'DEMO-3'])
})

test('a mirror that lacks issues outside the window fetches them by key and drops the deleted one', async () => {
  const state = world({ server: [issue(1), issue(3), issue(5), issue(6)] })
  await seed(state.ctx, [issue(1), issue(2), issue(3)])

  const result = await syncProject(state.ctx, 'c1', 'DEMO', net())

  expect([result.added, result.dropped]).toEqual([2, 1])
  expect(pageCalls(state.seen).map(c => c.args.jql)).toContain('key in (DEMO-5, DEMO-6) ORDER BY key ASC')
  expect(await keysOf(state.ctx)).toEqual(['DEMO-1', 'DEMO-3', 'DEMO-5', 'DEMO-6'])
})

test('missing keys come in chunks of 50', async () => {
  const state = world({ server: Array.from({ length: 130 }, (_, i) => issue(i + 1)) })
  await seed(state.ctx, Array.from({ length: 10 }, (_, i) => issue(i + 1)))

  const result = await syncProject(state.ctx, 'c1', 'DEMO', net())

  const byKey = pageCalls(state.seen).filter(c => String(c.args.jql).startsWith('key in ('))
  expect(byKey.map(c => String(c.args.jql).split(',').length)).toEqual([50, 50, 20])
  expect([result.added, result.dropped]).toEqual([120, 0])
  expect((await keysOf(state.ctx)).length).toBe(130)
})

test('a count that stays wrong after the reconcile throws count_mismatch and keeps the old mirror', async () => {
  const state = world({ server: [issue(1), issue(2), issue(3)], total: 5 })
  await seed(state.ctx, [issue(1), issue(2), issue(3)])
  const before = mirrorFiles(state.files)

  const error = await thrown(syncProject(state.ctx, 'c1', 'DEMO', net()))

  expect(error).toBeInstanceOf(SyncError)
  expect((error as SyncError).reason).toBe('count_mismatch')
  expect((error as SyncError).message).toContain('server 5, mirror 3')
  expect(mirrorFiles(state.files)).toBe(before)
})

test('a repeated cursor throws paging: cursor_repeat and keeps the old mirror', async () => {
  const state = world({ server: [issue(1)], paginate: 'cursor_repeat' })
  await seed(state.ctx, [issue(1)])
  const before = mirrorFiles(state.files)

  const error = await thrown(syncProject(state.ctx, 'c1', 'DEMO', net()))

  expect(error).toBeInstanceOf(SyncError)
  expect((error as SyncError).reason).toBe('paging: cursor_repeat')
  expect(mirrorFiles(state.files)).toBe(before)
})

test('a connector that rejects throws ConnectorError and keeps the old mirror', async () => {
  const state = world({ server: [issue(1)] })
  await seed(state.ctx, [issue(1)])
  const before = mirrorFiles(state.files)
  const down = world({ reject: true, files: state.files })

  const error = await thrown(syncProject(down.ctx, 'c1', 'DEMO', net()))

  expect(error).toBeInstanceOf(ConnectorError)
  expect(mirrorFiles(down.files)).toBe(before)
})

test('a project with no issue writes a mirror of zero records', async () => {
  const { ctx } = world({ server: [] })

  const result = await syncProject(ctx, 'c1', 'DEMO', net())

  expect(result.meta.count).toBe(0)
  expect(result.meta.watermark).toBe(null)
  expect((await readMirror(ctx, 'c1', 'DEMO'))!.records).toEqual([])
})

test('the work directory goes with rm -rf, after a failure too, and a path that is not a tmp directory stays', async () => {
  const ok = world({ server: [issue(1)] })
  await syncProject(ok.ctx, 'c1', 'DEMO', net())
  expect(ok.calls.filter(a => a[0] === 'rm')).toEqual([['rm', '-rf', '/var/folders/x/tmp.Ab12Cd']])

  const failed = world({ server: [issue(1)], paginate: 'cursor_repeat' })
  await thrown(syncProject(failed.ctx, 'c1', 'DEMO', net()))
  expect(failed.calls.filter(a => a[0] === 'rm')).toEqual([['rm', '-rf', '/var/folders/x/tmp.Ab12Cd']])

  const odd = world({ server: [issue(1)], mktemp: '/home/me/data' })
  await syncProject(odd.ctx, 'c1', 'DEMO', net())
  expect(odd.calls.filter(a => a[0] === 'rm' && a[1] === '-rf')).toEqual([])
})

test('a corrupt old mirror syncs in full', async () => {
  const state = world({ server: [issue(1), issue(2)] })
  await seed(state.ctx, [issue(1)])
  state.files[`${DIR}/meta.json`] = '{not json'

  const result = await syncProject(state.ctx, 'c1', 'DEMO', net())

  expect(result.meta.mode).toBe('full')
  expect(result.meta.count).toBe(2)
})

test('a node with no level uses the issue types of the project', async () => {
  const { ctx } = world({ server: [issue(1, OLD, { issuetype: { name: 'Epic' } })] })

  await syncProject(ctx, 'c1', 'DEMO', net())

  expect((await readMirror(ctx, 'c1', 'DEMO'))!.records[0]!.level).toBe(1)
})
