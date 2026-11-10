import type { ToolSpec } from 'claude-code'
import { resolveCloudId } from './cache'
import { typeEntries } from './issue-types'
import { ConnectorError, jira } from './jira'
import type { Net } from './jira'
import { runScript } from './script'
import type { Ctx } from './script'

// The fetch loop of the hierarchy review. It ports the runbook of the old fetcher
// agent, which a small model ran: plan the queries, count each one, fetch every page, prepare
// the input of `jw-review.sh check`, probe the empty containers, and prepare again. The
// jq scripts keep every rule. This code only calls Jira, saves each page as a file, and
// runs the scripts in order.

export type Plan = {
  name: string
  kind: 'count' | 'pages'
  tool: string
  jql: string
  fields: string[]
  maxResults: number
  save: string
  searchResultMode?: string
}
export type Counts = { containers: number; children: number; recent_closed: number; probe: number }
export type Saved = { query: string; page: number; path: string }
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

/** What the run knows so far. A failure reports all of it, so a later call can resume. */
type State = {
  workdir: string
  counts: Record<string, number>
  saved: Saved[]
  complete: string[]
  /** The query or step that runs now, for a failure that has no query of its own. */
  current: string
}

/** A stop that names its query and reason. It becomes an `ok: false` status. */
class Stop extends Error {
  constructor(
    readonly query: string,
    readonly reason: string,
  ) {
    super(reason)
    this.name = 'Stop'
  }
}

/** The page of a query with no issues. A constant, so no model ever copies a page. */
const EMPTY_PAGE = '{"issues":{"nodes":[],"pageInfo":{"hasNextPage":false}}}'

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

function parseJson(text: string): unknown {
  try {
    return JSON.parse(text)
  } catch {
    return undefined
  }
}

/** The plan lines that `queries` printed, one JSON object a line. */
function planLines(stdout: string): (Plan & { applies?: boolean })[] {
  return stdout
    .split('\n')
    .filter(l => l.trim() !== '')
    .map(l => parseJson(l) as Plan & { applies?: boolean })
}

/** The number of issues that a count query matches. A reply with no count never reads as 0. */
async function countOf($: Ctx, cloudId: string, line: Plan, net: Net): Promise<number> {
  const reply = await jira(
    $,
    line.tool,
    {
      cloudId,
      jql: line.jql,
      fields: line.fields,
      maxResults: line.maxResults,
      searchResultMode: 'count',
    },
    net,
  )
  const total = (reply.json as { issues?: { totalCount?: unknown } } | undefined)?.issues?.totalCount
  if (typeof total !== 'number' || !Number.isInteger(total) || total < 0) {
    throw new Stop(line.name, `the count reply of ${line.name} has no issues.totalCount`)
  }
  return total
}

/** Run `paginate` on one saved page. It names a fetch that does not end with exit 3. */
async function paginateStep(
  $: Ctx,
  name: string,
  state: string,
  total: number,
  path: string,
): Promise<{ done: boolean; cursor: string | undefined }> {
  const run = await runScript($, 'jw-review.sh', ['paginate', '--state', state, '--expect-count', String(total), path])
  if (run.exitCode === 3) {
    const error = (parseJson(run.stdout) as { error?: unknown } | undefined)?.error
    throw new Stop(name, typeof error === 'string' ? error : run.stderr.trim())
  }
  if (run.exitCode !== 0) {
    throw new Stop(name, `jw-review.sh paginate failed (exit ${run.exitCode}): ${run.stderr.trim()}`)
  }
  const out = parseJson(run.stdout) as { done?: unknown; cursor?: unknown } | undefined
  if (out?.done === true) return { done: true, cursor: undefined }
  if (out?.done === false && typeof out.cursor === 'string') return { done: false, cursor: out.cursor }
  throw new Stop(name, `jw-review.sh paginate printed no done flag and no cursor: ${run.stdout.trim()}`)
}

/** The cursors that `paginate` kept in a state file: one for each page that did not end the query. */
async function cursorsOf($: Ctx, name: string, state: string): Promise<string[]> {
  let text: unknown
  try {
    text = await $.fs.read(state)
  } catch (error) {
    throw new Stop(name, `the paging state ${state} cannot be read: ${error instanceof Error ? error.message : String(error)}`)
  }
  const cursors = typeof text === 'string' ? (parseJson(text) as { cursors?: unknown } | undefined)?.cursors : undefined
  if (!Array.isArray(cursors) || !cursors.every(c => typeof c === 'string')) {
    throw new Stop(name, `the paging state ${state} holds no list of cursors`)
  }
  return cursors as string[]
}

/**
 * Fetch every page of one query, save each as a file, and check its paging with
 * `paginate`. A query that saved pages in an earlier run goes on from the last cursor in
 * its state file, and its new pages are numbered after the pages that `paginate` counted.
 */
async function fetchQuery($: Ctx, cloudId: string, line: Plan, net: Net, st: State): Promise<void> {
  st.current = line.name
  const total = st.counts[line.name]!
  const state = `${st.workdir}/${line.name}.state`
  const pathOf = (page: number) => `${st.workdir}/${line.save.replace('{page}', String(page))}`

  if (total === 0) {
    st.saved = st.saved.filter(s => s.query !== line.name)
    const path = pathOf(1)
    await $.fs.write(path, EMPTY_PAGE)
    st.saved.push({ query: line.name, page: 1, path })
    await paginateStep($, line.name, state, total, path)
    st.complete.push(line.name)
    return
  }

  let page = 1
  let token: string | undefined
  if (st.saved.some(s => s.query === line.name)) {
    const cursors = await cursorsOf($, line.name, state)
    // Keep only the pages that `paginate` counted. A page that was saved and then failed is fetched again.
    st.saved = st.saved.filter(s => s.query !== line.name || s.page <= cursors.length)
    page = cursors.length + 1
    token = cursors[cursors.length - 1]
  }

  // `paginate` stops a fetch that does not end, and it does so first. This bound is a
  // backstop from the same count, so no loop here depends on Jira's cursors alone.
  const bounded = await runScript($, 'jw-review.sh', ['pages', String(total)])
  const bound = Number(bounded.stdout.trim())
  if (bounded.exitCode !== 0 || !Number.isInteger(bound)) {
    throw new Stop(line.name, `jw-review.sh pages failed (exit ${bounded.exitCode}): ${bounded.stderr.trim()}`)
  }

  for (; page <= bound + 2; page++) {
    const reply = await jira(
      $,
      line.tool,
      {
        cloudId,
        jql: line.jql,
        fields: line.fields,
        maxResults: line.maxResults,
        ...(token === undefined ? {} : { nextPageToken: token }),
      },
      net,
    )
    const path = pathOf(page)
    await $.fs.write(path, reply.text)
    st.saved.push({ query: line.name, page, path })
    const step = await paginateStep($, line.name, state, total, path)
    if (step.done) {
      st.complete.push(line.name)
      return
    }
    token = step.cursor
  }
  throw new Stop(line.name, 'page_bound')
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
  const types = await jira(
    $,
    'getJiraProjectIssueTypesMetadata',
    { cloudId, projectIdOrKey: project, maxResults: 200 },
    net,
  )
  typeEntries(types.json, project)
  const typesFile = `${st.workdir}/types.json`
  await $.fs.write(typesFile, types.text)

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
