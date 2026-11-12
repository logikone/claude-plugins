import { issueTypes } from './issue-types'
import type { Net } from './jira'
import { readMirror, toRecord, writeMirror } from './mirror'
import type { MirrorMeta, MirrorRecord } from './mirror'
import { countOf, fetchQuery, parseJson, Stop } from './paging'
import type { Plan, State } from './paging'
import type { Ctx } from './script'

// The sync of one project into its mirror. It lists issues through the paging loop that
// `review_fetch` runs, so `jw-review.sh paginate` stays the one judge of termination. A sync
// is all or nothing: every failure throws before `writeMirror`, and the old mirror stays.

export class SyncError extends Error {
  constructor(
    readonly reason: string,
    message: string,
  ) {
    super(message)
    this.name = 'SyncError'
  }
}

export type SyncResult = { meta: MirrorMeta; added: number; dropped: number }

/** The fields of every search of the mirror, and of the live read of one issue. */
export const FIELDS = [
  'summary',
  'status',
  'issuetype',
  'parent',
  'labels',
  'description',
  'created',
  'updated',
  'resolution',
  'resolutiondate',
]
/** `jw-review.sh paginate` bounds a fetch as ceil(N / 50) + 2, so every search asks for 50. */
const PAGE = 50
const DAY_MS = 86_400_000

const plan = (name: string, jql: string, fields: string[]): Plan => ({
  name,
  kind: 'pages',
  tool: 'searchJiraIssuesUsingJql',
  jql,
  fields,
  maxResults: PAGE,
  save: `${name}-{page}.json`,
})

/** Count one query, fetch every page of it, and return its nodes in page order. */
async function nodesOf($: Ctx, cloudId: string, line: Plan, net: Net, st: State): Promise<unknown[]> {
  st.counts[line.name] = await countOf($, cloudId, line, net)
  await fetchQuery($, cloudId, line, net, st)
  const nodes: unknown[] = []
  for (const saved of st.saved.filter(s => s.query === line.name)) {
    const page = parseJson(String(await $.fs.read(saved.path))) as { issues?: { nodes?: unknown } } | undefined
    const list = page?.issues?.nodes
    if (!Array.isArray(list)) throw new Stop(line.name, `the saved page ${saved.path} holds no issues.nodes`)
    nodes.push(...list)
  }
  return nodes
}

/**
 * The first day of an incremental search: two days before the date of the watermark. Jira
 * reads a JQL date in the viewer's time zone, and a timestamp keeps the zone of the site.
 * The two can differ by 26 hours, so two days never miss an update.
 */
function windowStart(watermark: string | null): string | undefined {
  const match = /^(\d{4})-(\d{2})-(\d{2})/.exec(watermark ?? '')
  if (match === null) return undefined
  const start = Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3])) - 2 * DAY_MS
  return new Date(start).toISOString().slice(0, 10)
}

const keyOf = (node: unknown): string | undefined => {
  const key = (node as { key?: unknown } | null)?.key
  return typeof key === 'string' ? key : undefined
}

/** Remove the work directory, and only a directory that `mktemp -d` made. A failure here changes no result. */
async function removeWorkdir($: Ctx, workdir: string): Promise<void> {
  if (!/^\/(?:.*\/)?tmp\.[A-Za-z0-9]+$/.test(workdir) || workdir.includes('..')) return
  try {
    await $.process.run(['rm', '-rf', workdir])
  } catch {
    // A leftover temp directory is not a failed sync.
  }
}

async function pull(
  $: Ctx,
  cloudId: string,
  project: string,
  net: Net,
  st: State,
  previous: { records: MirrorRecord[] } | undefined,
  since: string | undefined,
): Promise<SyncResult> {
  const types = await issueTypes($, { project, cloud_id: cloudId }, net)
  const levels = new Map(types.types.map(t => [t.name, t.hierarchyLevel]))

  const jql =
    since === undefined
      ? `project = "${project}" ORDER BY key ASC`
      : `project = "${project}" AND updated >= "${since}" ORDER BY key ASC`
  const nodes = await nodesOf($, cloudId, plan('listing', jql, FIELDS), net, st)

  const merged = new Map<string, MirrorRecord>()
  if (since !== undefined && previous !== undefined) for (const r of previous.records) merged.set(r.key, r)
  for (const node of nodes) {
    const record = toRecord(node, project, levels)
    merged.set(record.key, record)
  }

  st.current = 'count'
  const server = await countOf($, cloudId, plan('total', `project = "${project}"`, ['summary']), net)
  let added = 0
  let dropped = 0
  if (merged.size !== server) {
    const listed = await nodesOf($, cloudId, plan('keys', `project = "${project}" ORDER BY key ASC`, ['summary']), net, st)
    const onServer = new Set(listed.flatMap(n => keyOf(n) ?? []))
    for (const key of [...merged.keys()]) {
      if (!onServer.has(key)) {
        merged.delete(key)
        dropped++
      }
    }
    const missing = [...onServer].filter(key => !merged.has(key))
    for (let i = 0; i * PAGE < missing.length; i++) {
      const chunk = missing.slice(i * PAGE, (i + 1) * PAGE)
      const got = await nodesOf($, cloudId, plan(`missing-${i + 1}`, `key in (${chunk.join(', ')}) ORDER BY key ASC`, FIELDS), net, st)
      for (const node of got) {
        const record = toRecord(node, project, levels)
        merged.set(record.key, record)
        added++
      }
    }
    if (merged.size !== server) throw new SyncError('count_mismatch', `server ${server}, mirror ${merged.size}`)
  }

  // The latest `updated` as text. A zone offset can skew the order by hours, and the two-day window covers that.
  const stamps = [...merged.values()].flatMap(r => r.updated ?? [])
  const watermark = stamps.length === 0 ? null : stamps.reduce((a, b) => (b > a ? b : a))
  const meta = await writeMirror($, cloudId, project, [...merged.values()], {
    now: await $.clock.now(),
    watermark,
    mode: since === undefined ? 'full' : 'incremental',
    fetched: nodes.length,
  })
  return { meta, added, dropped }
}

/**
 * Sync one project. With no readable mirror it lists the whole project. Otherwise it lists the
 * issues updated in the window, then compares the server count with the merged count and
 * reconciles a difference by key. A difference that remains throws `count_mismatch`. A `Stop`
 * of the paging loop becomes `SyncError('paging: <reason>')`, and a `ConnectorError` passes through.
 */
export async function syncProject($: Ctx, cloudId: string, project: string, net: Net): Promise<SyncResult> {
  let previous: Awaited<ReturnType<typeof readMirror>>
  try {
    previous = await readMirror($, cloudId, project)
  } catch {
    previous = undefined // A mirror that cannot be read is rebuilt in full.
  }
  const since = previous === undefined ? undefined : windowStart(previous.meta.watermark)

  const st: State = { workdir: '', counts: {}, saved: [], complete: [], current: 'setup' }
  try {
    const made = await $.process.run(['mktemp', '-d'])
    const workdir = made.stdout.trim()
    if (made.exitCode !== 0 || workdir === '') {
      throw new SyncError('workdir', `mktemp -d failed: ${made.stderr.trim()}`)
    }
    st.workdir = workdir
    return await pull($, cloudId, project, net, st, previous, since)
  } catch (error) {
    if (error instanceof Stop) {
      throw new SyncError(`paging: ${error.reason}`, `the sync of ${project} stopped at ${error.query}: ${error.reason}`)
    }
    throw error
  } finally {
    await removeWorkdir($, st.workdir)
  }
}
