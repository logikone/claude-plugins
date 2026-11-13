import { buildIndex, rank } from '../../../plugins/jira-workflow/hooks/lib/bm25'
import { docsOf } from '../../../plugins/jira-workflow/hooks/lib/corpus'
import type { MirrorRecord } from '../../../plugins/jira-workflow/hooks/lib/mirror'
import { rankParents } from '../../../plugins/jira-workflow/hooks/lib/parents'
import { rankSimilar } from '../../../plugins/jira-workflow/hooks/lib/similar'

// A variant is one way to rank. The baseline calls the functions that the mod ships, so the
// eval measures the shipped tools. A candidate that ranks in another way adds an entry here,
// and the same cases then score both.

export type Variant = {
  name: string
  /** The rank of the current parent among the open containers one level up, or null when it is not ranked. */
  parentRank: (records: readonly MirrorRecord[], issue: MirrorRecord) => number | null
  /** The keys that match a text, best first, with `exclude` left out of the corpus. */
  similar: (records: readonly MirrorRecord[], query: string, exclude: string) => string[]
}

export const bm25: Variant = {
  name: 'bm25',
  parentRank: (records, issue) => rankParents(records, issue, 1).current?.rank ?? null,
  // Scope `all` keeps every issue, so `now` does not matter.
  similar: (records, query, exclude) =>
    rankSimilar(records, query, { scope: 'all', now: 0, exclude, limit: Infinity }).map(hit => hit.id),
}

/**
 * The ranking with another cap on the query terms. A query keeps its `maxTerms` rarest terms. Before 0.24.1 both
 * tools used 24. `similar_issues` still does, and `parent_candidates` uses `QUERY_TERMS`. A test holds this
 * variant to the shipped tools at those two caps, so the copy cannot drift from them.
 */
export const termsVariant = (maxTerms: number): Variant => ({
  name: `terms-${maxTerms}`,
  parentRank: (records, issue) => {
    const wanted = issue.level + 1
    const open = new Set(records.filter(r => r.level === wanted && r.category !== 'done' && r.key !== issue.key).map(r => r.key))
    if (open.size === 0) return null
    const hits = rank(buildIndex(docsOf(records.filter(r => r.key !== issue.key))), `${issue.summary}\n${issue.description}`, {
      accept: id => open.has(id),
      maxTerms,
    })
    const at = hits.findIndex(hit => hit.id === issue.parent)
    return at < 0 ? null : at + 1
  },
  similar: (records, query, exclude) =>
    rank(buildIndex(docsOf(records.filter(r => r.key !== exclude))), query, { accept: id => id !== exclude, maxTerms }).map(hit => hit.id),
})

export const VARIANTS: Record<string, Variant> = {
  bm25,
  'terms-24': termsVariant(24),
  'terms-100': termsVariant(100),
  'terms-all': termsVariant(Number.MAX_SAFE_INTEGER),
}
