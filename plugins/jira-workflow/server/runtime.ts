import { spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { access, mkdir, mkdtemp, readFile, readdir, rename, rm, writeFile } from 'node:fs/promises'
import { homedir, tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import type { Ctx } from '../hooks/lib/script'

export const pluginRoot = fileURLToPath(new URL('../', import.meta.url))
export const codexHome = process.env.CODEX_HOME || join(homedir(), '.codex')
export const tempPrefix = join(tmpdir(), 'tmp.')
export type HostRead = (tool: string, args: Record<string, unknown>) => Promise<unknown>

/** Accept a raw body or the MCP result envelope returned by the host. */
function jiraBody(result: unknown): unknown {
  if (typeof result !== 'object' || !result || !('content' in result) || !Array.isArray(result.content)) return result
  const text = result.content.filter(block => block?.type === 'text').map(block => block.text).join('\n')
  if ('isError' in result && result.isError === true) throw new Error(text || 'The Atlassian read failed')
  if ('structuredContent' in result && result.structuredContent != null) return result.structuredContent
  return JSON.parse(text)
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
export function runtime(cwd: string, read: HostRead): Ctx {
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
        return { exitCode: 0, stdout: await mkdtemp(tempPrefix), stderr: '' }
      }
      const run = spawnSync(cmd, args, {
        cwd, env, input: options?.stdin, timeout: options?.timeoutMs ?? 30000, encoding: 'utf8', maxBuffer: 4 * 1024 * 1024,
      })
      if (run.error) throw run.error
      return { exitCode: run.status ?? 1, stdout: run.stdout, stderr: run.stderr }
    } },
    mcp: { call: async (_server: string, tool: string, args: Record<string, unknown>) => {
      try {
        const result = jiraBody(await read(tool, args))
        return { content: [{ type: 'text', text: JSON.stringify(result) }], isError: false }
      } catch (error) {
        return { content: [{ type: 'text', text: error instanceof Error ? error.message : String(error) }], isError: true }
      }
    } },
  } as unknown as Ctx
}
