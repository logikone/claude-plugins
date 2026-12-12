import type { On } from 'claude-code'
import { configured } from './cache'
import type { IssueType } from './cache'
import { issueTypes } from './issue-types'
import { GUARD_PACE_MS, GUARD_PAUSE_MS, newNet } from './jira'
import type { Net } from './jira'
import type { Ctx } from './script'

/** The create tool of the V1 connector (`claude.ai Atlassian`) and of the V2 connector (`claude.ai Atlassian MCP`). */
const CREATE = /^mcp__claude_ai_Atlassian(_MCP)?__createJiraIssue$/
export const UNVERIFIED = 'jira-workflow: could not verify the issue type; the create goes on'

/** The read tool of the V1 connector and of the V2 connector. */
const READ = /^mcp__claude_ai_Atlassian(_MCP)?__getJiraIssue$/
/** A hint, not an error: some skills read all fields on purpose. It states no size, because no test checks one. */
export const WIDE_READ_WARNING =
  'jira-workflow: If you need only the summary, status, points, or sprint, use issue_brief. It returns a short summary of them.'
export const UNVERIFIED_READ = 'jira-workflow: could not check the read for a warning; the read goes on'

/**
 * Whether a `getJiraIssue` call asks for every field: `view: "full"` or `view: "evidence"`, or `fields`
 * as an array with an element `*all`, or as the string `*all`. The match is exact. A miss costs only a hint.
 *
 * `evidence` matches because a measurement on two V2 issues found its reply byte-identical to the `full`
 * reply (26,943 and 47,434 bytes). A V1 call with no `fields` does not match: it returns a fixed default
 * set of 13 built-in fields, and skills make it on purpose (`references/conventions.md`).
 */
export function isWideRead(e: object): boolean {
  const { view, fields } = e as { view?: unknown; fields?: unknown }
  if (view === 'full' || view === 'evidence') return true
  if (fields === '*all') return true
  return Array.isArray(fields) && fields.includes('*all')
}

type Block = { type: 'text'; text: string }

/**
 * The result with one warning block added. The engine gives a tool call the result
 * `{ result: [text blocks] }`, and it rejects any other shape. A failed read passes unchanged.
 */
export function withWarning<T extends object>(ran: T): T {
  const r = ran as { isError?: unknown; result?: unknown }
  if (r.isError === true || !Array.isArray(r.result)) return ran
  const block: Block = { type: 'text', text: WIDE_READ_WARNING }
  return { ...ran, result: [...r.result, block] }
}

type Target = { project: string; type: string; cloudId: string | undefined }

/**
 * The create call's project, type, and site, or `undefined` when the call names no project or no type.
 * The V1 tool names the type `issueTypeName`, and the V2 tool names it `issueType`.
 */
export function targetOf(e: object): Target | undefined {
  const { projectKey, issueTypeName, issueType, cloudId } = e as {
    projectKey?: unknown
    issueTypeName?: unknown
    issueType?: unknown
    cloudId?: unknown
  }
  const type = typeof issueTypeName === 'string' && issueTypeName !== '' ? issueTypeName : issueType
  if (typeof projectKey !== 'string' || projectKey === '') return undefined
  if (typeof type !== 'string' || type === '') return undefined
  return { project: projectKey, type, cloudId: typeof cloudId === 'string' ? cloudId : undefined }
}

function has(types: readonly IssueType[], type: string): boolean {
  const want = type.trim().toLowerCase()
  return types.some(t => t.name.trim().toLowerCase() === want)
}

/**
 * The deny message for a create call, or `undefined` when the call may go on. A type
 * that the cache lacks refreshes the list once, because the project may have gained
 * the type since. A list that was just fetched is not fetched again.
 */
export async function checkCreate($: Ctx, target: Target, net: Net): Promise<string | undefined> {
  const asked = { project: target.project, cloud_id: target.cloudId }
  const first = await issueTypes($, asked, net)
  if (has(first.types, target.type)) return undefined
  const fresh = first.source === 'jira' ? first : await issueTypes($, { ...asked, refresh: true }, net)
  if (has(fresh.types, target.type)) return undefined
  const valid = fresh.types.map(t => t.name).join(', ')
  return `jira-workflow: "${target.type}" is not an issue type of ${target.project}. Valid types: ${valid}.`
}

/**
 * Refuse a `createJiraIssue` call whose issue type the project does not have. The guard
 * denies for that reason only. A failure of the guard itself lets the call go on, with
 * a toast, and so does a budget overrun, because this hook has no `.catch` handler: the
 * engine then runs the call in the hook's place. The plugin-authoring guide suggests a
 * `.catch` that denies, and that would make the guard fail closed.
 *
 * `next` runs outside every `try`, so a failed create is never run twice.
 */
export function installGuard(on: On): void {
  installReadWarning(on)
  on('tool.call', { tool: CREATE }, async ($, e, next) => {
    const target = targetOf(e)
    if (target === undefined) return next(e)

    // A repo with no .jira-workflow.json gets no guard action at all: no check, no refresh after
    // a failed create, no Jira call, no toast, and no cache file. The plugin is installed at user
    // scope, so this hook sees the creates of every repo.
    let inScope = false
    let denial: string | undefined
    const net = newNet(GUARD_PACE_MS, { retries: 1, pauseMs: GUARD_PAUSE_MS })
    try {
      inScope = (await configured($)).ok
      if (inScope) denial = await checkCreate($, target, net)
    } catch {
      $.ui.toast(UNVERIFIED)
    }
    if (!inScope) return next(e)
    if (denial !== undefined) return { deny: denial }

    const ran = await next(e)
    if (ran.isError === true) {
      try {
        await issueTypes($, { project: target.project, cloud_id: target.cloudId, refresh: true }, net)
      } catch {
        // The list is a cache. The next create refreshes it again.
      }
    }
    return ran
  })
}

/**
 * Add the read warning to a successful wide `getJiraIssue` read. It never refuses a call, and
 * a fault lets the call go on with a toast. `next` runs outside every `try`, so a failed read
 * is never run twice. A repo with no `.jira-workflow.json` gets no action.
 */
export function installReadWarning(on: On): void {
  on('tool.call', { tool: READ }, async ($, e, next) => {
    if (!isWideRead(e)) return next(e)
    let inScope = false
    try {
      inScope = (await configured($)).ok
    } catch {
      $.ui.toast(UNVERIFIED_READ)
    }
    if (!inScope) return next(e)
    const ran = await next(e)
    try {
      return withWarning(ran)
    } catch {
      return ran
    }
  })
}
