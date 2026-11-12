import type { ToolSpec } from 'claude-code'
import { buildIndex, rank } from './bm25'
import { loadCorpus, requireProject } from './corpus'
import type { Net } from './jira'
import type { MirrorRecord } from './mirror'
import type { Ctx } from './script'
import { daysAgo, epoch } from './time'

const DAY_MS = 86_400_000
const DEFAULT_LIMIT = 20
/** A scan ranks at most this many old issues, the least recently changed first. The hook has a 10 s budget. */
export const MAX_OLD = 1000

/** An old open issue and the newer issue that shares its text. A hint, never a verdict. */
export type Pair = { old: string; newer: string; similarity: number; matched: string[] }

/**
 * Pairs of an old open issue of one project and the newer issue, in any mirrored project, that
 * shares most of its text. An issue is old when it is open and its last change, or else its
 * creation, lies more than `afterDays` days before `now`. A newer issue has a later creation
 * time, and it may be open or done. A parent and its child never pair: adding a child does not
 * change the parent, so a container looks old beside its own newer child. Each old issue keeps
 * its one best newer issue, and only when the similarity reaches `threshold`. Every record ranks
 * on its own text: a container's text would otherwise hold the old issue that it contains. The
 * scan ranks at most `MAX_OLD` old issues, the least recently changed first, and `scanned` and
 * `total` say how many it ranked and how many were old. Pairs sort by similarity, then by the
 * old key, and `limit` cuts the list.
 */
export function findSuperseded(
  records: readonly MirrorRecord[],
  o: { project: string; now: number; afterDays: number; threshold: number; limit: number },
): { pairs: Pair[]; scanned: number; total: number } {
  const index = buildIndex(records.map(r => ({ id: r.key, summary: r.summary, body: r.description })))
  const byKey = new Map(records.map(r => [r.key, r]))
  const born = new Map<string, number>()
  for (const r of records) {
    const at = epoch(r.created)
    if (at !== undefined) born.set(r.key, at)
  }

  const cutoff = o.now - o.afterDays * DAY_MS
  const touchedAt = (r: MirrorRecord): number | undefined => epoch(r.updated) ?? epoch(r.created)
  const olds = records
    .filter(r => r.project === o.project && r.category !== 'done' && born.has(r.key))
    .filter(r => {
      const touched = touchedAt(r)
      return touched !== undefined && touched < cutoff
    })
    .sort((a, b) => touchedAt(a)! - touchedAt(b)! || (a.key < b.key ? -1 : 1))
  const scanned = olds.slice(0, MAX_OLD)

  const pairs: Pair[] = []
  for (const old of scanned) {
    const since = born.get(old.key)!
    const [best] = rank(index, `${old.summary}\n${old.description}`, {
      limit: 1,
      accept: id => id !== old.key && (born.get(id) ?? -Infinity) > since && old.parent !== id && byKey.get(id)?.parent !== old.key,
    })
    if (best !== undefined && best.similarity >= o.threshold) {
      pairs.push({ old: old.key, newer: best.id, similarity: best.similarity, matched: best.matched })
    }
  }
  pairs.sort((a, b) => b.similarity - a.similarity || (a.old < b.old ? -1 : 1))
  return { pairs: pairs.slice(0, o.limit), scanned: scanned.length, total: olds.length }
}

export const SUPERSEDED_SPEC: ToolSpec = {
  name: 'superseded_scan',
  description:
    'List pairs of an old open issue of one project and a newer issue that shares most of its text, from the local Jira mirror. ' +
    'An issue is old when it has not changed for the configured number of days. A newer issue can be open or done. ' +
    'A parent and its child never pair. A scan ranks the 1,000 least recently changed old issues, and says when it cut the rest. ' +
    'The pairs are hints: each pair shares text, and a person decides whether the newer issue supersedes the old one. ' +
    'The answer shows when each mirror last synced.',
  inputSchema: {
    type: 'object',
    properties: {
      project: { type: 'string', description: 'The project key whose old open issues to scan, such as DEMO.' },
      limit: { type: 'integer', description: 'The most pairs to list. Default 20.' },
      refresh: { type: 'boolean', description: 'Sync the mirrors now, even when they are fresh.' },
    },
    required: ['project'],
  },
  isDeferred: false,
}

/** The age of the last change of an old issue, else the age of its creation. A date that does not parse shows nothing. */
function lastChange(old: MirrorRecord, now: number): string {
  const updated = daysAgo(now, old.updated)
  if (updated !== undefined) return `updated ${updated} d ago`
  const created = daysAgo(now, old.created)
  return created === undefined ? 'no date' : `created ${created} d ago`
}

/** The text that the `superseded_scan` tool returns to the model. */
export async function supersededScanTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string> {
  const project = typeof input.project === 'string' && input.project !== '' ? input.project : undefined
  if (project === undefined) throw new Error('superseded_scan needs a project key, such as "DEMO"')
  const limit = typeof input.limit === 'number' && Number.isInteger(input.limit) && input.limit >= 1 ? input.limit : DEFAULT_LIMIT

  const corpus = await loadCorpus($, { refresh: input.refresh === true }, net)
  requireProject(corpus, project)

  const { pairs, scanned, total } = findSuperseded(corpus.records, {
    project,
    now: corpus.now,
    afterDays: corpus.settings.superseded_after_days,
    threshold: corpus.settings.superseded_threshold,
    limit,
  })
  const lines = [...corpus.header]
  const cut = scanned < total
  if (cut) lines.push(`Scanned the ${scanned.toLocaleString('en-US')} oldest of ${total.toLocaleString('en-US')} old issues.`)
  if (pairs.length === 0) {
    lines.push(cut ? 'No scanned issue has a close newer match.' : 'No old open issue has a close newer match.')
    return lines.join('\n')
  }
  lines.push('Hints only. Each pair shares text. A person decides whether one supersedes the other.')
  const byKey = new Map(corpus.records.map(r => [r.key, r]))
  pairs.forEach((pair, i) => {
    const old = byKey.get(pair.old)!
    const newer = byKey.get(pair.newer)!
    lines.push(
      `${i + 1}. ${old.key} [${old.status} · ${lastChange(old, corpus.now)}] ${old.summary}`,
      `   -> ${newer.key} [${newer.status} · created ${daysAgo(corpus.now, newer.created)} d ago] similarity ${pair.similarity.toFixed(2)} (matched: ${pair.matched.join(', ')})`,
      `      ${newer.summary}`,
    )
  })
  return lines.join('\n')
}
