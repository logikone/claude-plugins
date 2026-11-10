import { resolveCloudId } from './cache'
import { ConnectorError, jira } from './jira'
import type { Net } from './jira'
import { runScript } from './script'
import type { Ctx } from './script'

// The fetch loop of the hierarchy review. It ports the runbook of the old
// jira-review-fetcher agent: plan the queries, count each one, fetch every page, and
// prepare the input of `jw-review.sh check`. The jq scripts keep every rule. This code
// only calls Jira, saves each page as a file, and runs the scripts in order.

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
export type Status =
  | { ok: true; applies: false }
  | { ok: true; input: string; counts: Counts; complete: string[] }
  | {
      ok: false
      query: string
      reason: string
      complete: string[]
      counts: Record<string, number>
      saved: Saved[]
      workdir: string
    }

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

function failure(st: State, query: string, reason: string): Status {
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

/** Fetch every page of one query, save each as a file, and check its paging with `paginate`. */
async function fetchQuery($: Ctx, cloudId: string, line: Plan, net: Net, st: State): Promise<void> {
  st.current = line.name
  const total = st.counts[line.name]!
  const state = `${st.workdir}/${line.name}.state`
  const pathOf = (page: number) => `${st.workdir}/${line.save.replace('{page}', String(page))}`

  if (total === 0) {
    const path = pathOf(1)
    await $.fs.write(path, EMPTY_PAGE)
    st.saved.push({ query: line.name, page: 1, path })
    await paginateStep($, line.name, state, total, path)
    st.complete.push(line.name)
    return
  }

  // `paginate` stops a fetch that does not end, and it does so first. This bound is a
  // backstop from the same count, so no loop here depends on Jira's cursors alone.
  const bounded = await runScript($, 'jw-review.sh', ['pages', String(total)])
  const bound = Number(bounded.stdout.trim())
  if (bounded.exitCode !== 0 || !Number.isInteger(bound)) {
    throw new Stop(line.name, `jw-review.sh pages failed (exit ${bounded.exitCode}): ${bounded.stderr.trim()}`)
  }

  let token: string | undefined
  for (let page = 1; page <= bound + 2; page++) {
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

/** Join the saved pages into the input of `check`, and save it as prepared.json. */
async function prepareInput($: Ctx, st: State, typesFile: string): Promise<string> {
  st.current = 'prepare'
  const flags = (flag: string, query: string) => st.saved.filter(s => s.query === query).flatMap(s => [flag, s.path])
  const run = await runScript($, 'jw-review.sh', [
    'prepare',
    '--types',
    typesFile,
    ...flags('--containers', 'containers'),
    ...flags('--children', 'children'),
    ...flags('--recent-closed', 'recent-closed'),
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
  const made = await $.process.run(['mktemp', '-d'])
  const workdir = made.stdout.trim()
  if (made.exitCode !== 0 || workdir === '') throw new Stop('setup', `mktemp -d failed: ${made.stderr.trim()}`)
  st.workdir = workdir
  const cloudId = await resolveCloudId($, cloudGiven, net)

  st.current = 'types'
  const types = await jira(
    $,
    'getJiraProjectIssueTypesMetadata',
    { cloudId, projectIdOrKey: project, maxResults: 200 },
    net,
  )
  const typesFile = `${workdir}/types.json`
  await $.fs.write(typesFile, types.text)

  st.current = 'plan'
  const planned = await runScript($, 'jw-review.sh', ['queries', '--types', typesFile, '--project', project])
  if (planned.exitCode !== 0) {
    throw new Stop('plan', `jw-review.sh queries failed (exit ${planned.exitCode}): ${planned.stderr.trim()}`)
  }
  const lines = planned.stdout
    .split('\n')
    .filter(l => l.trim() !== '')
    .map(l => parseJson(l) as Plan & { applies?: boolean })
  if (lines.length === 1 && lines[0]!.applies === false) return { ok: true, applies: false }

  // Every count comes before the first page, so the counts and the pages see the same data.
  for (const line of lines) {
    if (line.kind !== 'count') continue
    st.current = line.name
    st.counts[line.name] = await countOf($, cloudId, line, net)
  }
  for (const line of lines) {
    if (line.kind === 'pages') await fetchQuery($, cloudId, line, net, st)
  }

  const input = await prepareInput($, st, typesFile)
  return {
    ok: true,
    input,
    counts: {
      containers: st.counts['containers'] ?? 0,
      children: st.counts['children'] ?? 0,
      recent_closed: st.counts['recent-closed'] ?? 0,
      probe: 0,
    },
    complete: [...st.complete],
  }
}

/**
 * Fetch and prepare the Jira data of one hierarchy review. Every failure comes back as
 * an `ok: false` status that names the query, the reason, and what was saved. A
 * connector failure never produces an empty page, an empty type list, or a smaller report.
 */
export async function reviewFetch(
  $: Ctx,
  input: { project: string; cloud_id?: string; previous?: Status },
  net: Net,
): Promise<Status> {
  const st: State = { workdir: '', counts: {}, saved: [], complete: [], current: 'setup' }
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
