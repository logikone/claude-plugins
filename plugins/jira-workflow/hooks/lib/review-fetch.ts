import type { ToolSpec } from 'claude-code'
import { resolveCloudId } from './cache'
import { discoverIssueTypes } from './issue-types'
import { ConnectorError } from './jira'
import type { Net } from './jira'
import { countOf, fetchQuery, parseJson, planLines, Stop } from './paging'
import type { Plan, Saved, State } from './paging'
import { runScript } from './script'
import type { Ctx } from './script'

// The fetch loop of the hierarchy review. It ports the runbook of the old fetcher
// agent, which a small model ran: plan the queries, count each one, fetch every page, prepare
// the input of `jw-review.sh check`, probe the empty containers, and prepare again. The
// jq scripts keep every rule. This code only calls Jira, saves each page as a file, and
// runs the scripts in order.

export type Counts = { containers: number; children: number; recent_closed: number; probe: number }
export type Failure = {
  ok: false
  query: string
  reason: string
  complete: string[]
  counts: Record<string, number>
  saved: Saved[]
  workdir: string
}
export type Status =
  | { ok: true; applies: false }
  | { ok: true; input: string; counts: Counts; complete: string[] }
  | Failure

/**
 * A failure with one of these reasons must not resume: the same fetch provably does not
 * end. `paginate` names them when it stops a fetch with exit 3.
 */
const NON_RESUMABLE = new Set(['cursor_repeat', 'no_new_keys', 'page_bound'])

function failure(st: State, query: string, reason: string): Failure {
  return {
    ok: false,
    query,
    reason,
    complete: [...st.complete],
    counts: { ...st.counts },
    saved: [...st.saved],
    workdir: st.workdir,
  }
}

/**
 * Count every query of a plan, then fetch every page. Every count comes before the first
 * page, so the counts and the pages see the same data. A query that has a count keeps it,
 * and a query that is complete is not fetched again, so a resumed run never counts or
 * fetches work that an earlier run finished.
 */
async function runPlan($: Ctx, cloudId: string, plan: Plan[], net: Net, st: State): Promise<void> {
  for (const line of plan) {
    if (line.kind !== 'count' || st.counts[line.name] !== undefined) continue
    st.current = line.name
    st.counts[line.name] = await countOf($, cloudId, line, net)
  }
  for (const line of plan) {
    if (line.kind === 'pages' && !st.complete.includes(line.name)) await fetchQuery($, cloudId, line, net, st)
  }
}

/** Join the saved pages into the input of `check`, and save it as prepared.json. */
async function prepareInput($: Ctx, st: State, typesFile: string, withProbe: boolean): Promise<string> {
  st.current = 'prepare'
  const flags = (flag: string, query: string) => st.saved.filter(s => s.query === query).flatMap(s => [flag, s.path])
  const probes = withProbe ? st.saved.filter(s => s.query.startsWith('probe-')).flatMap(s => ['--probe', s.path]) : []
  const run = await runScript($, 'jw-review.sh', [
    'prepare',
    '--types',
    typesFile,
    ...flags('--containers', 'containers'),
    ...flags('--children', 'children'),
    ...flags('--recent-closed', 'recent-closed'),
    ...probes,
  ])
  if (run.exitCode !== 0) {
    throw new Stop('prepare', run.stderr.trim() || `jw-review.sh prepare failed (exit ${run.exitCode})`)
  }
  const input = `${st.workdir}/prepared.json`
  await $.fs.write(input, run.stdout)
  return input
}

async function fetchAll($: Ctx, project: string, cloudGiven: string | undefined, net: Net, st: State): Promise<Status> {
  st.current = 'setup'
  if (st.workdir === '') {
    const made = await $.process.run(['mktemp', '-d'])
    const workdir = made.stdout.trim()
    if (made.exitCode !== 0 || workdir === '') throw new Stop('setup', `mktemp -d failed: ${made.stderr.trim()}`)
    st.workdir = workdir
  }
  const cloudId = await resolveCloudId($, cloudGiven, net)

  st.current = 'types'
  const discovered = await discoverIssueTypes($, cloudId, project, net, { levels: true })
  const typesFile = `${st.workdir}/types.json`
  // jw-review.sh needs a level for every type that it reads. A type with no known level has no
  // issue in the project, so the review has nothing to read of it.
  await $.fs.write(typesFile, JSON.stringify({ issueTypes: discovered.filter(t => typeof t.hierarchyLevel === 'number') }))

  st.current = 'plan'
  const planned = await runScript($, 'jw-review.sh', ['queries', '--types', typesFile, '--project', project])
  if (planned.exitCode !== 0) {
    throw new Stop('plan', `jw-review.sh queries failed (exit ${planned.exitCode}): ${planned.stderr.trim()}`)
  }
  const plan = planLines(planned.stdout)
  if (plan.length === 1 && plan[0]!.applies === false) return { ok: true, applies: false }

  await runPlan($, cloudId, plan, net, st)
  // The first prepare never holds a probe page. The probe plan reads its output, and a
  // probe page would change which containers count as empty.
  let input = await prepareInput($, st, typesFile, false)

  st.current = 'probe'
  const probed = await runScript($, 'jw-review.sh', ['queries', '--probe-from', input])
  if (probed.exitCode !== 0) {
    throw new Stop('probe', `jw-review.sh queries --probe-from failed (exit ${probed.exitCode}): ${probed.stderr.trim()}`)
  }
  const probePlan = planLines(probed.stdout)
  if (probePlan.length > 0) {
    await runPlan($, cloudId, probePlan, net, st)
    input = await prepareInput($, st, typesFile, true)
  }

  const probe = Object.entries(st.counts)
    .filter(([name]) => name.startsWith('probe-'))
    .reduce((sum, [, n]) => sum + n, 0)
  return {
    ok: true,
    input,
    counts: {
      containers: st.counts['containers'] ?? 0,
      children: st.counts['children'] ?? 0,
      recent_closed: st.counts['recent-closed'] ?? 0,
      probe,
    },
    complete: [...st.complete],
  }
}

/**
 * Fetch and prepare the Jira data of one hierarchy review. Every failure comes back as
 * an `ok: false` status that names the query, the reason, and what was saved. A
 * connector failure never produces an empty page, an empty type list, or a smaller report.
 *
 * `previous` is the failure of an earlier run. The run then uses that workdir and those
 * counts, skips the queries that finished, and goes on from the last cursor. A count taken
 * later could differ from the count that the saved pages were fetched under, and `check`
 * would then exit 2, so a count that exists is never taken again.
 */
export async function reviewFetch(
  $: Ctx,
  input: { project: string; cloud_id?: string; previous?: Status },
  net: Net,
): Promise<Status> {
  const previous = input.previous
  const resuming = previous !== undefined && previous.ok === false
  if (resuming && NON_RESUMABLE.has(previous.reason)) return previous

  const st: State = resuming
    ? {
        workdir: previous.workdir,
        counts: { ...previous.counts },
        saved: [...previous.saved],
        complete: [...previous.complete],
        current: 'setup',
      }
    : { workdir: '', counts: {}, saved: [], complete: [], current: 'setup' }
  try {
    return await fetchAll($, input.project, input.cloud_id, net, st)
  } catch (error) {
    if (error instanceof Stop) return failure(st, error.query, error.reason)
    if (error instanceof ConnectorError) {
      return failure(st, st.current, `connector: ${error.reason}: ${error.message}`)
    }
    throw error
  }
}

export const REVIEW_FETCH_SPEC: ToolSpec = {
  name: 'review_fetch',
  description:
    'Fetch and prepare the Jira data of one hierarchy review, for one project, in one call. ' +
    'It returns one JSON status. On success the status holds `input`, the path of the prepared file, and `counts`, ' +
    'the four server counts: pass both to `jw-review.sh check`. On failure `ok` is false, and the status names the query, ' +
    'the reason, and the pages that were saved. Pass the whole failure object as `previous` to resume that run. ' +
    'Do not resume when the reason is cursor_repeat, no_new_keys, or page_bound, because the same fetch does not end.',
  inputSchema: {
    type: 'object',
    properties: {
      project: { type: 'string', description: 'The project key, such as DEMO.' },
      cloud_id: { type: 'string', description: 'The Atlassian cloud ID or site URL. Omit it to use the cached one.' },
      previous: { type: 'object', description: 'The failure object of an earlier run. Pass it to resume that run.' },
    },
    required: ['project'],
  },
  isDeferred: false,
}

/** A failure status that came back through a tool call. Anything else is not a failure to resume. */
function asFailure(value: unknown): Failure | undefined {
  const v = (typeof value === 'string' ? parseJson(value) : value) as Partial<Failure> | undefined
  if (typeof v !== 'object' || v === null || v.ok !== false) return undefined
  const ok =
    typeof v.query === 'string' &&
    typeof v.reason === 'string' &&
    typeof v.workdir === 'string' &&
    Array.isArray(v.complete) &&
    v.complete.every(c => typeof c === 'string') &&
    typeof v.counts === 'object' &&
    v.counts !== null &&
    Object.values(v.counts).every(n => typeof n === 'number') &&
    Array.isArray(v.saved) &&
    v.saved.every(s => typeof s?.query === 'string' && typeof s.page === 'number' && typeof s.path === 'string')
  return ok ? (v as Failure) : undefined
}

/** The text that the `review_fetch` tool returns to the model: the status as one line of JSON. */
export async function reviewFetchTool(
  $: Ctx,
  input: Record<string, unknown>,
  net: Net,
): Promise<{ text: string; isError?: true }> {
  const project = input.project
  if (typeof project !== 'string' || project === '') {
    throw new Error('review_fetch needs a project key, such as "DEMO"')
  }
  let previous: Failure | undefined
  if (input.previous !== undefined) {
    previous = asFailure(input.previous)
    if (previous === undefined) throw new Error('previous must be the failure object that an earlier review_fetch returned')
  }
  const status = await reviewFetch(
    $,
    { project, cloud_id: typeof input.cloud_id === 'string' ? input.cloud_id : undefined, previous },
    net,
  )
  return status.ok ? { text: JSON.stringify(status) } : { text: JSON.stringify(status), isError: true }
}
