import { randomUUID } from 'node:crypto'
import { mkdir, readdir, readFile, rename, rm } from 'node:fs/promises'
import { join } from 'node:path'
import { configured, issueTypesGet } from '../hooks/lib/cache'
import { checkCreate, isWideRead, targetOf, UNVERIFIED, WIDE_READ_WARNING } from '../hooks/lib/guard'
import { ConnectorError, GUARD_PACE_MS, GUARD_PAUSE_MS, newNet } from '../hooks/lib/jira'
import { runScript, type Ctx } from '../hooks/lib/script'
import { digest, privateWrite, runtime, stateRoot } from './runtime'

type Target = NonNullable<ReturnType<typeof targetOf>>
type Decision = { decision: 'allow' | 'deny'; reason?: string }
const receipts = join(stateRoot, 'guard')
const required = 'Run issue_types with project, cloud_id, validate_create and the current Codex thread before this create.'
const deny = (reason: string) => ({
  hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: 'deny', permissionDecisionReason: reason },
})

async function receiptKey(ctx: Ctx, target: Target, thread: string) {
  const root = await runScript(ctx, 'jw-config.sh', ['root'])
  if (root.exitCode !== 0) throw new Error('Could not resolve the Jira workspace')
  return digest([root.stdout.trim(), thread, target.cloudId, target.project, target.type.trim().toLowerCase()])
}

/** Remove expired receipts by their immutable filenames and return the remaining names. */
async function activeReceipts() {
  await mkdir(receipts, { recursive: true, mode: 0o700 })
  const active: string[] = []
  for (const name of await readdir(receipts)) {
    const expiry = /^(\d+)-/.exec(name)
    if (!expiry) continue
    if (Number(expiry[1]) <= Date.now()) await rm(join(receipts, name), { force: true })
    else if (!name.includes('.')) active.push(name)
  }
  return active.sort().reverse()
}

/** A connector failure can permit one create in the session that requested the check. */
export async function preflight(ctx: Ctx, target: Target, thread: string, hostError: () => boolean): Promise<Decision> {
  const key = await receiptKey(ctx, target, thread)
  await activeReceipts()
  let decision: Decision
  try {
    const net = newNet(GUARD_PACE_MS, { retries: 1, pauseMs: GUARD_PAUSE_MS })
    const denial = await checkCreate(ctx, target, net)
    decision = denial ? { decision: 'deny', reason: denial } : { decision: 'allow' }
  } catch (error) {
    if (!(error instanceof ConnectorError) || !hostError()) throw error
    decision = { decision: 'allow', reason: UNVERIFIED }
  }
  const name = (Date.now() + 120000) + '-' + key + '-' + randomUUID()
  await privateWrite(join(receipts, name), JSON.stringify(decision))
  return decision
}

async function consume(ctx: Ctx, target: Target, thread: string): Promise<Decision | undefined> {
  const key = await receiptKey(ctx, target, thread)
  for (const name of await activeReceipts()) {
    if (!name.includes('-' + key + '-')) continue
    const path = join(receipts, name)
    const claim = path + '.' + randomUUID()
    try {
      await rename(path, claim)
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') continue
      throw error
    }
    try {
      return JSON.parse(await readFile(claim, 'utf8'))
    } finally {
      await rm(claim, { force: true })
    }
  }
}

/** The matcher in `hooks/codex.json` pins the real tool. The guard accepts any server name, so the CI smoke can use a fixture server. */
const READ_TOOL = /^mcp__[a-z0-9_]+__atlassian_getjiraissue$/

/**
 * The read warning for Codex: one hint on a wide, successful `getJiraIssue` read. It warns only on a
 * positive success shape, so any odd event gets `{}`. It never denies, and any fault returns `{}`.
 */
export async function readWarning(event: Record<string, any>): Promise<Record<string, unknown>> {
  try {
    if (event.hook_event_name !== 'PostToolUse') return {}
    const response = event.tool_response
    if (response === null || typeof response !== 'object' || Array.isArray(response)) return {}
    if (response.isError !== undefined && response.isError !== false) return {}
    const input = event.tool_input
    if (input === null || typeof input !== 'object' || !isWideRead(input)) return {}
    const ctx = runtime(event.cwd ?? process.cwd(), async () => { throw new Error(required) })
    if (!(await configured(ctx)).ok) return {}
    return { hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: WIDE_READ_WARNING } }
  } catch {
    return {}
  }
}

async function hook(event: Record<string, any>) {
  if (READ_TOOL.test(event.tool_name?.toLowerCase() ?? '')) return readWarning(event)
  if (event.tool_name?.toLowerCase() !== 'mcp__codex_apps__atlassian_createjiraissue' || !event.tool_input) return {}
  const target = targetOf(event.tool_input)
  if (!target) return {}
  const ctx = runtime(event.cwd ?? process.cwd(), async () => { throw new Error(required) })
  if (!(await configured(ctx)).ok) return {}
  if (event.hook_event_name === 'PostToolUse') {
    if (event.tool_response?.isError === true) {
      if (target.cloudId) await runScript(ctx, 'jw-cache.sh', ['forget', 'issue-types', target.project, '--site', target.cloudId])
      return { hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: 'Refresh issue_types before the next create.' } }
    }
    return {}
  }
  if (event.hook_event_name !== 'PreToolUse') return {}
  const verdict = event.session_id ? await consume(ctx, target, event.session_id) : undefined
  if (verdict?.decision === 'deny') return deny(verdict.reason ?? required)
  if (verdict?.decision === 'allow') return verdict.reason ? { systemMessage: verdict.reason } : {}
  const cached = target.cloudId ? await issueTypesGet(ctx, target.project, target.cloudId) : undefined
  const valid = cached?.some(entry => entry.name.trim().toLowerCase() === target.type.trim().toLowerCase())
  return valid ? {} : deny(required)
}

if (import.meta.main) {
  let pre = false
  try {
    const event = await Bun.stdin.json()
    pre = event.hook_event_name === 'PreToolUse'
    console.log(JSON.stringify(await hook(event)))
  } catch {
    console.log(JSON.stringify(pre ? deny(required) : {}))
  }
}
