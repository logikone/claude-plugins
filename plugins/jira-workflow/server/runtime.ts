import { spawnSync } from 'node:child_process'
import { createHash, randomUUID } from 'node:crypto'
import { access, mkdir, mkdtemp, readFile, readdir, realpath, rename, rm, writeFile } from 'node:fs/promises'
import { homedir, tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import type { Ctx } from '../hooks/lib/script'

export const pluginRoot = fileURLToPath(new URL('../', import.meta.url))
export const codexHome = process.env.CODEX_HOME || join(homedir(), '.codex')
export const stateRoot = join(codexHome, 'jira-workflow')
export const reviewRoot = join(stateRoot, 'reviews')
export const digest = (parts: unknown[]) => createHash('sha256').update(JSON.stringify(parts)).digest('hex')
/** An error reported by the authenticated host read. */
export class HostReadError extends Error {}

export type HostRead = (tool: string, args: Record<string, unknown>) => Promise<unknown>

function object(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/** Convert Codex's REST response to the issue connection that the shared tools consume. */
function jiraBody(tool: string, result: unknown): unknown {
  if (object(result) && Array.isArray(result.content)) {
    const text = result.content.filter(block => block?.type === 'text').map(block => block.text).join('\n')
    if (result.isError === true) throw new HostReadError(text || 'The Atlassian read failed')
    result = result.structuredContent ?? JSON.parse(text)
  }
  const body = object(result) && object(result.data) ? result.data : result
  if (!object(body)) return body
  if (tool === 'getJiraIssue' && typeof body.key === 'string') return { issues: { nodes: [body] } }
  if (tool !== 'searchJiraIssuesUsingJql' || !Array.isArray(body.issues)) return body
  if (typeof body.totalCount === 'number' && body.isLast === undefined) {
    return { issues: { totalCount: body.totalCount } }
  }
  if (typeof body.isLast !== 'boolean') throw new Error('The Atlassian search omitted its isLast flag')
  if (!body.isLast && (typeof body.nextPageToken !== 'string' || !body.nextPageToken)) {
    throw new Error('The Atlassian search omitted its next page token')
  }
  return { issues: { nodes: body.issues, pageInfo: { hasNextPage: !body.isLast, endCursor: body.nextPageToken } } }
}

export async function privateWrite(path: string, body: string) {
  await mkdir(dirname(path), { recursive: true, mode: 0o700 })
  const temp = path + '.' + randomUUID()
  try {
    await writeFile(temp, body, { mode: 0o600, flag: 'wx' })
    await rename(temp, path)
  } finally {
    await rm(temp, { force: true })
  }
}

/** Supply local files, plugin scripts and authenticated reads to the shared operations. */
export function runtime(cwd: string, read: HostRead, settings: { site?: string; review?: boolean; onHostError?: (failed: boolean) => void } = {}): Ctx {
  let currentSite = settings.site
  const env = { ...process.env }
  delete env.CLAUDE_PROJECT_DIR
  return {
    plugin: { root: pluginRoot, name: 'jira-workflow' },
    env: { get: async (name: string) => name === 'CLAUDE_CONFIG_DIR' ? codexHome : process.env[name] },
    ui: { toast: (message: string) => console.error(message) },
    clock: { now: async () => Date.now(), sleep: Bun.sleep },
    fs: {
      exists: (path: string) => access(path).then(() => true, () => false),
      read: (path: string) => readFile(path, 'utf8'),
      write: privateWrite,
      list: (path: string) => readdir(path, { withFileTypes: true }),
    },
    process: { run: async ([cmd, ...args]: string[], options?: { stdin?: string; timeoutMs?: number }) => {
      if (cmd === 'mktemp' && args.length === 1 && args[0] === '-d') {
        let parent = tmpdir()
        if (settings.review) {
          await mkdir(reviewRoot, { recursive: true, mode: 0o700 })
          parent = await realpath(reviewRoot)
        }
        return { exitCode: 0, stdout: await mkdtemp(join(parent, 'tmp.')), stderr: '' }
      }
      if (cmd === 'bash' && args[0]?.endsWith('/jw-cache.sh') &&
          (args[1] === 'issue-types' || (args[1] === 'forget' && args[2] === 'issue-types'))) {
        if (!currentSite) {
          const cached = spawnSync(cmd, [args[0], 'cloud-id', 'get'], { cwd, env, encoding: 'utf8' })
          if (cached.error || (cached.status !== 0 && cached.status !== 1)) throw new Error('Cannot read the cached cloud ID')
          currentSite = cached.stdout.trim()
        }
        if (!currentSite && args[2] === 'get') return { exitCode: 1, stdout: '', stderr: '' }
        if (!currentSite) throw new Error('Issue-type cache writes require a site')
        args[3] = 'codex:' + digest([currentSite, args[3]])
      }
      const run = spawnSync(cmd, args, {
        cwd, env, input: options?.stdin, timeout: options?.timeoutMs ?? 30000, encoding: 'utf8', maxBuffer: 4 * 1024 * 1024,
      })
      if (run.error) throw run.error
      if (run.status === 0 && cmd === 'bash' && args[0]?.endsWith('/jw-cache.sh') && args[1] === 'cloud-id') {
        currentSite = args[2] === 'put' ? args[3] : run.stdout.trim()
      }
      return { exitCode: run.status ?? 1, stdout: run.stdout, stderr: run.stderr }
    } },
    mcp: { call: async (_server: string, tool: string, args: Record<string, unknown>) => {
      if (typeof args.cloudId === 'string') currentSite = args.cloudId
      settings.onHostError?.(false)
      try {
        const full = tool === 'getJiraIssue' || (tool === 'searchJiraIssuesUsingJql' && args.searchResultMode !== 'count')
        const result = jiraBody(tool, await read(tool, full ? { ...args, view: 'full' } : args))
        return { content: [{ type: 'text', text: JSON.stringify(result) }], isError: false }
      } catch (error) {
        settings.onHostError?.(error instanceof HostReadError)
        return { content: [{ type: 'text', text: error instanceof Error ? error.message : String(error) }], isError: true }
      }
    } },
  } as unknown as Ctx
}
