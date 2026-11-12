import type { ToolSpec } from 'claude-code'
import { buildIndex, rank } from './bm25'
import type { Hit } from './bm25'
import { describe, docsOf, liveIssue, loadCorpus, requireProject } from './corpus'
import type { Net } from './jira'
import type { MirrorRecord } from './mirror'
import type { Ctx } from './script'
import { epoch } from './time'

/** A done issue counts as recent work when it closed this many days ago or fewer. */
export const RECENT_DAYS = 90
const DAY_MS = 86_400_000
const DEFAULT_LIMIT = 8

type Scope = 'open' | 'recent' | 'all'

function inScope(record: MirrorRecord, scope: Scope, now: number): boolean {
  if (scope === 'all' || record.category !== 'done') return true
  if (scope === 'open') return false
  const closed = epoch(record.resolved)
  return closed !== undefined && now - closed <= RECENT_DAYS * DAY_MS
}

/**
 * The records that match a text, in the scope, best first. `exclude` leaves out one key, and
 * its text too: a container's document holds the summaries of its children, so the excluded
 * issue would otherwise raise its own parent.
 */
export function rankSimilar(
  records: readonly MirrorRecord[],
  query: string,
  o: { scope: Scope; now: number; project?: string; exclude?: string; limit: number },
): Hit[] {
  const byKey = new Map(records.map(r => [r.key, r]))
  const index = buildIndex(docsOf(records.filter(r => r.key !== o.exclude)))
  return rank(index, query, {
    limit: o.limit,
    accept: id => {
      const record = byKey.get(id)!
      return id !== o.exclude && (o.project === undefined || record.project === o.project) && inScope(record, o.scope, o.now)
    },
  })
}

export const SIMILAR_SPEC: ToolSpec = {
  name: 'similar_issues',
  description:
    'Rank the issues of the local Jira mirror by text similarity to a text or to one issue. ' +
    'Call it before you create an issue, to find one that already covers the work. ' +
    'It costs no Jira call when the mirror is fresh, and it shows when each mirror last synced. ' +
    'Give a short text, such as a drafted summary: a query keeps its 24 rarest terms, so a long text lowers every similarity. ' +
    'A query by key uses the whole summary and description, so its similarities run lower: compare its hits by rank. ' +
    'The ranking is text similarity, not judgment: read the hits and decide whether one covers the work.',
  inputSchema: {
    type: 'object',
    properties: {
      text: { type: 'string', description: 'The text to match, such as a drafted summary and description. Give this or key.' },
      key: { type: 'string', description: 'An issue key, such as DEMO-12, whose own text is the query. Give this or text.' },
      scope: {
        type: 'string',
        enum: ['recent', 'open', 'all'],
        description: 'recent (the default): open issues and issues done in the last 90 days. open: open issues only. all: every issue.',
      },
      project: { type: 'string', description: 'Keep one project of the repo. Omit it to search every mirrored project.' },
      limit: { type: 'integer', description: 'The most hits to list. Default 8.' },
      refresh: { type: 'boolean', description: 'Sync the mirrors now, even when they are fresh.' },
    },
  },
  isDeferred: false,
}

const label = (text: string): string => {
  const flat = text.replace(/\s+/g, ' ').trim()
  return flat.length > 60 ? `${flat.slice(0, 60)}…` : flat
}

/** The text that the `similar_issues` tool returns to the model. */
export async function similarIssuesTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string> {
  const text = typeof input.text === 'string' && input.text.trim() !== '' ? input.text : undefined
  const key = typeof input.key === 'string' && input.key !== '' ? input.key : undefined
  if ((text === undefined) === (key === undefined)) {
    throw new Error('similar_issues needs text or key, not both and not neither')
  }
  const scope = input.scope === undefined ? 'recent' : input.scope
  if (scope !== 'recent' && scope !== 'open' && scope !== 'all') throw new Error('scope must be recent, open, or all')
  const limit = typeof input.limit === 'number' && Number.isInteger(input.limit) && input.limit >= 1 ? input.limit : DEFAULT_LIMIT
  const project = typeof input.project === 'string' && input.project !== '' ? input.project : undefined

  const corpus = await loadCorpus($, { refresh: input.refresh === true }, net)
  if (project !== undefined) requireProject(corpus, project)
  let query = text ?? ''
  // The exclusion uses the key of the issue that was read, which can differ from the input in case.
  let exclude: string | undefined
  if (key !== undefined) {
    const issue = corpus.records.find(r => r.key === key) ?? (await liveIssue($, key, net))
    query = `${issue.summary}\n${issue.description}`
    exclude = issue.key
  }

  const hits = rankSimilar(corpus.records, query, { scope, now: corpus.now, project, exclude, limit })
  const byKey = new Map(corpus.records.map(r => [r.key, r]))
  const lines = [...corpus.header, `Query: ${key ?? label(text!)}`]
  if (hits.length === 0) {
    const narrowed = scope !== 'all' || project !== undefined
    lines.push(
      narrowed
        ? `No issue shares a term with the query within scope ${scope}${project === undefined ? '' : `, project ${project}`}.`
        : 'No issue shares a term with the query.',
    )
    return lines.join('\n')
  }
  hits.forEach((hit, i) => {
    const record = byKey.get(hit.id)!
    lines.push(
      `${i + 1}. ${hit.id} [${describe(record, corpus.now)}] similarity ${hit.similarity.toFixed(2)} (matched: ${hit.matched.join(', ')})`,
      `   ${record.summary}`,
    )
  })
  const threshold = corpus.settings.similar_threshold
  const close = hits.filter(h => h.similarity >= threshold).map(h => h.id)
  lines.push(
    close.length > 0
      ? `At or above the threshold (${threshold}): ${close.join(', ')}`
      : `None at or above the threshold (${threshold}).`,
  )
  return lines.join('\n')
}
