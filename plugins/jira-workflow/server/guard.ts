import { createHash, randomUUID } from 'node:crypto'
import { readFile, rename, rm } from 'node:fs/promises'
import { join } from 'node:path'
import { configured } from '../hooks/lib/cache'
import { checkCreate, targetOf, UNVERIFIED } from '../hooks/lib/guard'
import { GUARD_PACE_MS, GUARD_PAUSE_MS, newNet } from '../hooks/lib/jira'
import { runScript, type Ctx } from '../hooks/lib/script'
import { codexHome, privateWrite, runtime } from './runtime'

type Target = NonNullable<ReturnType<typeof targetOf>>
type Decision = { decision: 'allow' | 'deny'; reason?: string }
const allow: Decision = { decision: 'allow' }

async function check(ctx: Ctx, target: Target): Promise<Decision> {
  try {
    const net = newNet(GUARD_PACE_MS, { retries: 1, pauseMs: GUARD_PAUSE_MS })
    const denial = await checkCreate(ctx, target, net)
    return denial ? { decision: 'deny', reason: denial } : allow
  } catch {
    return { decision: 'allow', reason: UNVERIFIED }
  }
}

async function receipt(ctx: Ctx, target: Target) {
  const root = await runScript(ctx, 'jw-config.sh', ['root'])
  if (root.exitCode !== 0) throw new Error('Could not resolve the Jira workspace')
  const key = [root.stdout.trim(), target.cloudId ?? '', target.project, target.type.trim().toLowerCase()]
  const digest = createHash('sha256').update(JSON.stringify(key)).digest('hex')
  return join(codexHome, 'jira-workflow', 'guard', digest)
}

/** Keep the host-assisted check available to the short-lived create hook. */
export async function preflight(ctx: Ctx, target: Target) {
  const verdict = await check(ctx, target)
  await privateWrite(await receipt(ctx, target), JSON.stringify({ ...verdict, expires: Date.now() + 120000 }))
  return verdict
}

async function consume(ctx: Ctx, target: Target): Promise<Decision | undefined> {
  const path = await receipt(ctx, target)
  const claim = path + '.' + randomUUID()
  try {
    await rename(path, claim)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return
    throw error
  }
  try {
    const saved = JSON.parse(await readFile(claim, 'utf8'))
    if (saved.expires > Date.now() && (saved.decision === 'allow' || saved.decision === 'deny')) return saved
  } finally {
    await rm(claim, { force: true })
  }
}

async function hook(event: Record<string, any>) {
  if (event.tool_name?.toLowerCase() !== 'mcp__codex_apps__atlassian_createjiraissue' || !event.tool_input) return {}
  const target = targetOf(event.tool_input)
  if (!target) return {}
  const ctx = runtime(event.cwd ?? process.cwd(), async () => { throw new Error('The host connector requires a preflight') })
  if (!(await configured(ctx)).ok) return {}
  if (event.hook_event_name === 'PostToolUse') {
    if (event.tool_response?.isError === true) {
      await runScript(ctx, 'jw-cache.sh', ['forget', 'issue-types', target.project])
      return { hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: 'Refresh issue_types before the next create.' } }
    }
    return {}
  }
  if (event.hook_event_name !== 'PreToolUse') return {}
  const verdict = await consume(ctx, target) ?? await check(ctx, target)
  if (verdict.decision === 'deny') return {
    hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: 'deny', permissionDecisionReason: verdict.reason },
  }
  return verdict.reason ? { systemMessage: verdict.reason } : {}
}

if (import.meta.main) {
  try { console.log(JSON.stringify(await hook(await Bun.stdin.json()))) }
  catch { console.log(JSON.stringify({ systemMessage: UNVERIFIED })) }
}
