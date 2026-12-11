import { only } from './connector-world'
import type { Dialect } from './connector-world'
import { fakeCtx, fakeProcess, ran } from './fake-ctx'
import { configHierarchy, paginateCursorRepeat, paginateDone, paginateMore, sectionsOk } from './fixtures'
import type { Run } from './script'
import { envOf, memoryFs, rmAnswer } from './memory-world'

// A fake of Jira and the scripts beneath the mirror modules, for tests of the sync and of the
// tools that load the mirror. The server holds issues of any project, and a search reads its
// project from the JQL. No module of the plugin imports this file.

export const DIR = '/h/.claude/jira-workflow/mirror/c1/DEMO'
export const SETTINGS = { max_age_hours: 12, similar_threshold: 0.6, superseded_after_days: 180, superseded_threshold: 0.45 }

export const NOW = Date.parse('2026-11-12T12:00:00.000Z')
export const OLD = '2026-10-01T00:00:00.000+0000'
export const TYPES = {
  issueTypes: [
    { id: '1', name: 'Story', subtask: false, hierarchyLevel: 0 },
    { id: '2', name: 'Epic', subtask: false, hierarchyLevel: 1 },
  ],
  total: 2,
}

export type Node = { key: string; fields: Record<string, unknown> }
export const issue = (n: number, updated = OLD, fields: Record<string, unknown> = {}, project = 'DEMO'): Node => ({
  key: `${project}-${n}`,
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
const numberOf = (n: Node) => Number(n.key.slice(n.key.lastIndexOf('-') + 1))

export type Opts = {
  server?: Node[]
  /** What every count of exactly `project = "X"` says. */
  total?: number
  /** The projects of the repo. Default DEMO. */
  projects?: string[]
  /** Settings that replace the defaults of `jw-config.sh mirror`. */
  settings?: Partial<typeof SETTINGS>
  paginate?: 'cursor_repeat'
  reject?: boolean
  mktemp?: string
  files?: Record<string, string>
  mtimes?: Record<string, number>
  tmpdir?: string
  cloudId?: string
  rawDirOwned?: boolean
  rawDirSymlink?: boolean
  find?: Run
  dorFields?: Run
  resolve?: Run
  /** Make the connector reject this call. */
  fail?: (tool: string, args: Record<string, unknown>) => boolean
  /** What `getJiraIssue` answers, in place of the server's own node. */
  live?: unknown
  /** The connected Atlassian connector. Default v1. The v2 server lists issue types as an executeRead operation, with no hierarchy level. */
  connector?: Dialect
  /** The issue types that the v2 server lists, in place of the defaults. */
  types?: { id: string; name: string; subtask: boolean }[]
  /** The reply of `jw-config.sh hierarchy`. Default: the recorded defaults. */
  hierarchy?: Run
  /** The sections that `jw-sections.sh` prints for a description. Default: the recorded reply for any text. */
  sections?: (stdin: string) => Record<string, string>
}

export const world = (o: Opts = {}) => {
  const server = [...(o.server ?? [])].sort((a, b) => numberOf(a) - numberOf(b))
  const files: Record<string, string> = { ...o.files }
  const mtimes = { ...o.mtimes }
  const seen = { mcp: [] as { tool: string; args: Record<string, unknown> }[], toasts: [] as string[], sectionsStdin: [] as string[] }

  const select = (jql: string): Node[] => {
    const keys = /key in \(([^)]*)\)/.exec(jql)
    if (keys !== null) {
      const wanted = keys[1]!.split(',').map(k => k.trim())
      return server.filter(n => wanted.includes(n.key))
    }
    const project = /project = "([A-Z0-9]+)"/.exec(jql)?.[1]
    const inProject = server.filter(n => project === undefined || n.key.startsWith(`${project}-`))
    const since = /updated >= "(\d{4}-\d{2}-\d{2})"/.exec(jql)
    if (since !== null) return inProject.filter(n => String(n.fields.updated).slice(0, 10) >= since[1]!)
    return inProject
  }
  const text = (value: unknown) => ({
    content: [{ type: 'text', text: typeof value === 'string' ? value : JSON.stringify(value) }],
    isError: false,
  })

  const { process, calls } = fakeProcess((argv, init) => {
    const [cmd, script, sub] = argv
    if (script?.endsWith('jw-config.sh') === true && sub === 'get' && argv[3] === 'jira_projects') {
      return ran(`${(o.projects ?? ['DEMO']).join('\n')}\n`)
    }
    if (script?.endsWith('jw-config.sh') === true && sub === 'mirror') {
      return ran(`${JSON.stringify({ ...SETTINGS, ...o.settings })}\n`)
    }
    if (script?.endsWith('jw-cache.sh') === true && sub === 'cloud-id') return ran((o.cloudId ?? 'c1') + '\n')
    if (script?.endsWith('jw-config.sh') === true && sub === 'hierarchy') return o.hierarchy ?? configHierarchy
    if (script?.endsWith('jw-dor.sh') === true && sub === 'fields') {
      return o.dorFields ?? ran(JSON.stringify([
        'summary', 'description', 'status', 'issuetype', 'assignee', 'parent', 'customfield_10016', 'customfield_10020',
      ]))
    }
    if (script?.endsWith('jw-resolve.sh') === true) {
      return o.resolve ?? ran(JSON.stringify({
        points_field: { field_id: 'customfield_10016', field_name: 'Story Points', type: 'number' },
        sprint_field: { field_id: 'customfield_10020' },
      }))
    }
    if (cmd === 'mkdir' && argv.slice(1, 4).join(' ') === '-p -m 700') return ran()
    if (cmd === 'test' && script === '-O') return ran('', o.rawDirOwned === false ? 1 : 0)
    if (cmd === 'test' && script === '!' && sub === '-L') return ran('', o.rawDirSymlink ? 1 : 0)
    if (cmd === 'find' && argv.slice(2).join(' ') === '-type f -mmin +1440 -delete') {
      if (o.find) return o.find
      for (const path of Object.keys(files)) {
        if (path.startsWith(`${argv[1]}/`) && NOW - (mtimes[path] ?? NOW) > 24 * 3600000) {
          delete files[path]
          delete mtimes[path]
        }
      }
      return ran()
    }
    if (script?.endsWith('jw-sections.sh') === true) {
      const stdin = init?.stdin ?? ''
      seen.sectionsStdin.push(stdin)
      const out = o.sections !== undefined ? o.sections(stdin) : stdin.trim() === '' ? {} : JSON.parse(sectionsOk.stdout)
      return ran(`${JSON.stringify(out)}\n`)
    }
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
    env: envOf({ HOME: '/h', TMPDIR: o.tmpdir ?? '' }),
    fs: memoryFs(files),
    ui: { toast: (text: string) => void seen.toasts.push(text) },
    clock: { now: async () => NOW, sleep: async () => {} },
    mcp: {
      call: only(o.connector ?? 'v1', async (_server: string, tool: string, args: Record<string, unknown>) => {
        seen.mcp.push({ tool, args })
        if (o.reject === true) throw new Error('connector gone')
        if (o.fail?.(tool, args) === true) throw new Error('connector gone')
        if (tool === 'getJiraProjectIssueTypesMetadata') return text(TYPES)
        if (tool === 'executeRead' && args.name === 'listJiraProjectIssueTypesMetadata') {
          const types = o.types ?? TYPES.issueTypes.map(({ hierarchyLevel: _level, ...rest }) => rest)
          return text({ data: { issueTypes: types, total: types.length, startAt: 0, maxResults: 50 } })
        }
        if (tool === 'getJiraIssue') {
          if (o.live !== undefined) return text(o.live)
          const found = server.find(n => n.key === args.issueIdOrKey)
          // The live reply of getJiraIssue holds the issue under issues.nodes, as a search does.
          return found === undefined ? { content: [{ type: 'text', text: 'not found' }], isError: true } : text({ issues: { nodes: [found] } })
        }
        if (tool !== 'searchJiraIssuesUsingJql') throw new Error(`unexpected tool ${tool}`)
        const jql = String(args.jql)
        const matches = select(jql)
        if (args.searchResultMode === 'count') {
          const total = /^project = "[A-Z0-9]+"$/.test(jql) && o.total !== undefined ? o.total : matches.length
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
      }),
    },
  })
  return { ctx, files, seen, calls }
}
