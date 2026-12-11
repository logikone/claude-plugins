import type { On } from 'claude-code'
import type { Engine } from 'claude-code/testing'
import { notConnected, serverOf } from './connector-world'
import type { Dialect } from './connector-world'
import { configHierarchy, sectionsOk } from './fixtures'

// A fixture for tests that boot the plugin through the engine. The fakes sit beneath
// the plugin, so the real hooks, the engine's static scan of the module, and the real
// result shapes all run. No module of the plugin imports this file.

export const CREATE = 'mcp__claude_ai_Atlassian__createJiraIssue'
export const CREATE_V2 = 'mcp__claude_ai_Atlassian_MCP__createJiraIssue'
export const READ = 'mcp__claude_ai_Atlassian__getJiraIssue'
export const READ_V2 = 'mcp__claude_ai_Atlassian_MCP__getJiraIssue'

export const METADATA = {
  startAt: 0,
  maxResults: 200,
  total: 3,
  issueTypes: [
    { id: '10075', name: 'Story', subtask: false, hierarchyLevel: 0 },
    { id: '10000', name: 'Epic', subtask: false, hierarchyLevel: 1 },
    { id: '10076', name: 'Sub-task', subtask: true, hierarchyLevel: -1 },
  ],
}

export type World = {
  /** Whether the repo root holds .jira-workflow.json. Default true. */
  configured?: boolean
  /** The issue types that the cache holds for every project. `undefined` is a miss. */
  cached?: unknown
  /** Make `jw-config.sh root` exit with this code, so the config gate faults. */
  rootExit?: number
  /** Make `jw-cache.sh issue-types get` exit with this code. */
  cacheGetExit?: number
  /** 'ok' answers `metadata`. 'reject' makes every connector call reject. */
  connector?: 'ok' | 'reject'
  /** The connected Atlassian connector. Default v1. The v2 server answers the type listing with no hierarchy level. */
  dialect?: Dialect
  /** What the connector answers for the issue-type metadata. Default METADATA. */
  metadata?: unknown
  /** Make the create call itself end in an error. */
  createFails?: boolean
  /** Make the `getJiraIssue` call end in an error. */
  readFails?: boolean
  /** The files that exist, by absolute path. A write adds to them. */
  files?: Record<string, string>
  /** The environment variables. HOME is /h unless set here. */
  env?: Record<string, string>
  /** What `$.clock.now()` answers. Default 1,700,000,000,000. */
  now?: number
  /** The `jira_projects` of the repo. Default DEMO. */
  projects?: string[]
  /** Answers any other process call. Return `undefined` to refuse it. */
  process?: (argv: readonly string[]) => { exitCode: number; stdout: string; stderr?: string } | undefined
}

export type Seen = {
  process: (readonly string[])[]
  mcp: { tool: string; args: unknown }[]
  sleeps: number[]
  toasts: string[]
  /** What the mod wrote with `$.fs.write`, by path. */
  written: Record<string, string>
  /** The tools whose calls reached the bottom of the chain, so no hook above answered them. */
  reached: string[]
  registered: { name: string; isDeferred?: boolean; inputSchema?: Record<string, unknown> }[]
}

export const puts = (seen: Seen) => seen.process.filter(argv => argv.includes('put'))

export async function boot($: Engine, on: On, world: World = {}): Promise<Seen> {
  const seen: Seen = { process: [], mcp: [], sleeps: [], toasts: [], written: {}, reached: [], registered: [] }
  const cache = new Map<string, unknown>([['c1/DEMO', world.cached]])
  const files: Record<string, string> = { ...world.files }
  const done = (stdout = '', exitCode = 0) => ({
    value: { exitCode, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false },
  })

  on('process.run', (_, e) => {
    seen.process.push(e.argv)
    const [cmd, a, b, c, , f] = e.argv
    if (cmd === 'test') return done('', world.configured === false ? 1 : 0)
    if (a?.endsWith('jw-config.sh') && b === 'root') return world.rootExit === undefined ? done('/work\n') : done('', world.rootExit)
    if (a?.endsWith('jw-cache.sh') && b === 'issue-types' && c === 'get') {
      if (world.cacheGetExit !== undefined) return done('', world.cacheGetExit)
      const entry = cache.get(e.argv.at(-1) + '/' + e.argv[4])
      return entry === undefined ? done('', 1) : done(JSON.stringify(entry))
    }
    if (a?.endsWith('jw-cache.sh') && b === 'issue-types' && c === 'put') {
      cache.set(e.argv.at(-1) + '/' + e.argv[4], JSON.parse(f ?? 'null'))
      return done()
    }
    if (a?.endsWith('jw-cache.sh') && b === 'cloud-id' && c === 'get') return done('c1\n')
    if (a?.endsWith('jw-config.sh') && b === 'get' && c === 'jira_projects') return done(`${(world.projects ?? ['DEMO']).join('\n')}\n`)
    if (a?.endsWith('jw-config.sh') && b === 'hierarchy') return done(configHierarchy.stdout)
    if (a?.endsWith('jw-sections.sh')) return done(sectionsOk.stdout)
    if (a?.endsWith('jw-config.sh') && b === 'mirror') {
      return done('{"max_age_hours":12,"similar_threshold":0.6,"superseded_after_days":180,"superseded_threshold":0.45}\n')
    }
    const other = world.process?.(e.argv)
    if (other !== undefined) return { value: { stderr: '', isStdoutTruncated: false, isStderrTruncated: false, ...other } }
    return { deny: `unexpected process call: ${e.argv.join(' ')}` }
  })
  on('mcp.call', (_, e) => {
    if (e.server !== serverOf(world.dialect ?? 'v1')) return { deny: notConnected(e.tool, e.server).message }
    seen.mcp.push({ tool: e.tool, args: e.args })
    if (world.connector === 'reject') return { deny: 'connector gone' }
    const reply =
      world.dialect === 'v2' && world.metadata === undefined
        ? { data: { ...METADATA, issueTypes: METADATA.issueTypes.map(({ hierarchyLevel: _level, ...rest }) => rest) } }
        : (world.metadata ?? METADATA)
    return { value: { content: [{ type: 'text', text: JSON.stringify(reply) }], isError: false } }
  })
  on('clock.sleep', (_, e) => {
    seen.sleeps.push(e.ms)
    return { value: undefined }
  })
  on('fs.write', (_, e) => {
    seen.written[e.path] = e.text
    files[e.path] = e.text
    return { value: undefined }
  })
  on('fs.read', (_, e) => {
    const text = files[e.path]
    return text === undefined ? { deny: `ENOENT ${e.path}` } : { value: text }
  })
  on('fs.exists', (_, e) => ({ value: files[e.path] !== undefined }))
  on('fs.list', (_, e) => ({
    value: Object.keys(files)
      .filter(p => p.startsWith(`${e.path}/`) && !p.slice(e.path.length + 1).includes('/'))
      .map(p => ({ name: p.slice(e.path.length + 1), kind: 'file' as const, size: files[p]!.length, mtimeMs: 0, isLink: false })),
  }))
  on('env.get', (_, e) => ({ value: world.env?.[e.name] ?? (e.name === 'HOME' ? '/h' : undefined) }))
  on('clock.now', () => ({ value: world.now ?? 1_700_000_000_000 }))
  on('ui.toast', (_, e) => {
    seen.toasts.push(e.text)
    return { value: undefined }
  })
  on('tool.register', (_, e) => {
    seen.registered.push(e)
    return { value: { tool: `mcp__jira-workflow__${e.name}` } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  // The bottom of the chain: it stands for the engine, which runs the tool itself.
  on('tool.call', (_, e) => {
    seen.reached.push(e.tool)
    if (e.tool === CREATE && world.createFails === true) {
      return { isError: true as const, result: 'Jira rejected the create', text: 'Jira rejected the create' }
    }
    if (e.tool === READ || e.tool === READ_V2) {
      if (world.readFails === true) return { isError: true as const, result: 'Jira read failed', text: 'Jira read failed' }
      return { result: [{ type: 'text' as const, text: 'issue' }] }
    }
    return { result: [{ type: 'text' as const, text: 'ok' }] }
  })

  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  return seen
}
