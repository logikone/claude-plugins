import { jira } from './jira'
import type { Net } from './jira'
import { runScript } from './script'
import type { Ctx } from './script'

// The paging loop of a Jira search: count the query, fetch every page, save each page as a
// file, and let `jw-review.sh paginate` judge when the fetch ends. `review_fetch` and the
// mirror sync both run it. The jq script keeps the one rule for termination.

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

export type Saved = { query: string; page: number; path: string }

/** What the run knows so far. A failure reports all of it, so a later call can resume. */
export type State = {
  workdir: string
  counts: Record<string, number>
  saved: Saved[]
  complete: string[]
  /** The query or step that runs now, for a failure that has no query of its own. */
  current: string
}

/** A stop that names its query and reason. It becomes an `ok: false` status. */
export class Stop extends Error {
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

export function parseJson(text: string): unknown {
  try {
    return JSON.parse(text)
  } catch {
    return undefined
  }
}

/** The plan lines that `queries` printed, one JSON object a line. */
export function planLines(stdout: string): (Plan & { applies?: boolean })[] {
  return stdout
    .split('\n')
    .filter(l => l.trim() !== '')
    .map(l => parseJson(l) as Plan & { applies?: boolean })
}

/** The number of issues that a count query matches. A reply with no count never reads as 0. */
export async function countOf($: Ctx, cloudId: string, line: Plan, net: Net): Promise<number> {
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
export async function fetchQuery($: Ctx, cloudId: string, line: Plan, net: Net, st: State): Promise<void> {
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
