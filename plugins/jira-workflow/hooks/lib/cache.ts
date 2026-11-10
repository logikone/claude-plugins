import { ConnectorError, jira } from './jira'
import type { Net } from './jira'
import { runScript } from './script'
import type { Ctx } from './script'

// `$` goes only to function declarations in this module graph. The engine scans the
// hooks module and refuses a `$` that reaches a const arrow or a callback parameter.
// `jw-cache.sh` is the only writer of the cache file, and every call here runs with
// no `cwd`, so `jw-config.sh root` and `jw-cache.sh` agree about the root.

export type IssueType = { id: string; name: string; subtask: boolean; hierarchyLevel: number }

const failed = (what: string, exitCode: number, stderr: string): Error =>
  new Error(`${what} failed (exit ${exitCode}): ${stderr.trim()}`)

/** The cached issue types of a project. A miss (exit 1) is `undefined`. */
export async function issueTypesGet($: Ctx, project: string): Promise<IssueType[] | undefined> {
  const run = await runScript($, 'jw-cache.sh', ['issue-types', 'get', project, '--json'])
  if (run.exitCode === 1) return undefined
  if (run.exitCode !== 0) throw failed('jw-cache.sh issue-types get', run.exitCode, run.stderr)
  return JSON.parse(run.stdout) as IssueType[]
}

/** Replace the cached issue types of a project. */
export async function issueTypesPut($: Ctx, project: string, types: readonly IssueType[]): Promise<void> {
  const run = await runScript($, 'jw-cache.sh', ['issue-types', 'put', project, JSON.stringify(types)])
  if (run.exitCode !== 0) throw failed('jw-cache.sh issue-types put', run.exitCode, run.stderr)
}

/**
 * Whether the repo has opted in to jira-workflow: its root holds `.jira-workflow.json`.
 * Without the file, `jw-cache.sh path` falls back to the current directory, and a
 * cache write would leave a file in any repo. The mod acts only in a configured repo.
 */
export async function configured($: Ctx): Promise<{ ok: true } | { ok: false; root: string }> {
  const rootRun = await runScript($, 'jw-config.sh', ['root'])
  const root = rootRun.stdout.trim()
  if (rootRun.exitCode !== 0 || root === '') throw failed('jw-config.sh root', rootRun.exitCode, rootRun.stderr)
  const found = await $.process.run(['test', '-f', `${root}/.jira-workflow.json`])
  return found.exitCode === 0 ? { ok: true } : { ok: false, root }
}

/** The Atlassian cloud ID: the given one, else the cached one, else the first accessible site. */
export async function resolveCloudId($: Ctx, given: string | undefined, net: Net): Promise<string> {
  if (given !== undefined && given !== '') return given

  const cached = await runScript($, 'jw-cache.sh', ['cloud-id', 'get'])
  if (cached.exitCode === 0 && cached.stdout.trim() !== '') return cached.stdout.trim()
  if (cached.exitCode > 1) throw failed('jw-cache.sh cloud-id get', cached.exitCode, cached.stderr)

  const reply = await jira($, 'getAccessibleAtlassianResources', {}, net)
  const first: unknown = Array.isArray(reply.json) ? reply.json[0] : undefined
  const id = typeof first === 'object' && first !== null ? (first as { id?: unknown }).id : undefined
  if (typeof id !== 'string' || id === '') {
    throw new ConnectorError('tool_error', 'getAccessibleAtlassianResources returned no Atlassian site')
  }

  const put = await runScript($, 'jw-cache.sh', ['cloud-id', 'put', id])
  if (put.exitCode !== 0) throw failed('jw-cache.sh cloud-id put', put.exitCode, put.stderr)
  return id
}
