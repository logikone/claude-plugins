import type { ToolSpec } from 'claude-code'
import { buildIndex, rank } from './bm25'
import type { Hit } from './bm25'
import { describe, docsOf, liveIssue, loadCorpus } from './corpus'
import type { Net } from './jira'
import type { MirrorRecord } from './mirror'
import type { Ctx } from './script'

const DEFAULT_LIMIT = 10

/**
 * The query of this tool is the whole text of an issue, so it can hold hundreds of terms. The default cap of 24
 * keeps the rarest ones, and a long description fills it with identifiers that one other issue holds. The word
 * that names the parent, such as a vendor or a subsystem, is common and drops out. The retrieval eval in
 * `dev/jira-workflow/eval` measured it on the DEMO mirror, 563 issues: a cap of 100 raises hit@10 from 83% to 95% and hit@1
 * from 55% to 66%.
 */
export const QUERY_TERMS = 100

/** The current parent of an issue, ranked among the candidates, or the reason that it is not. */
export type Current = { key: string; rank: number | null; similarity: number | null; why: string | null }
export type Parents = { candidates: Hit[]; total: number; current: Current | null }

/**
 * Rank the open containers one level above an issue by the text of the issue. A container's
 * text includes the summaries of its children. `limit` cuts the list that the answer shows,
 * and the rank of the current parent counts over every candidate. The issue is left out of
 * every document, so its own text does not raise its current parent. A sub-task throws,
 * because its parent type is fixed.
 */
export function rankParents(records: readonly MirrorRecord[], issue: MirrorRecord, limit: number): Parents {
  if (issue.level < 0) throw new Error('a sub-task has a fixed parent type; no container candidates')
  const wanted = issue.level + 1
  const open = new Set(
    records.filter(r => r.level === wanted && r.category !== 'done' && r.key !== issue.key).map(r => r.key),
  )
  const hits =
    open.size === 0
      ? []
      : rank(buildIndex(docsOf(records.filter(r => r.key !== issue.key))), `${issue.summary}\n${issue.description}`, {
          accept: id => open.has(id),
          maxTerms: QUERY_TERMS,
        })

  let current: Current | null = null
  if (issue.parent !== null) {
    const parent = records.find(r => r.key === issue.parent)
    const at = parent === undefined ? -1 : hits.findIndex(h => h.id === parent.key)
    let why: string | null = null
    if (parent === undefined) why = 'not in the mirror'
    else if (parent.category === 'done') why = 'closed'
    else if (parent.level !== wanted) why = `not at level ${wanted}`
    else if (at < 0) why = 'shares no term with the issue'
    current = {
      key: issue.parent,
      rank: why === null ? at + 1 : null,
      similarity: why === null ? hits[at]!.similarity : null,
      why,
    }
  }
  return { candidates: hits.slice(0, limit), total: open.size, current }
}

export const PARENT_CANDIDATES_SPEC: ToolSpec = {
  name: 'parent_candidates',
  description:
    'Rank the open containers one level above an issue, in every mirrored project, by text similarity to the issue. ' +
    'A container is ranked on its own text and on the summaries of its children. ' +
    'The answer shows where the current parent ranks. The ranking is text similarity, not judgment: ' +
    'read the candidates and decide where the issue belongs. It shows when each mirror last synced. A sub-task has no candidates.',
  inputSchema: {
    type: 'object',
    properties: {
      key: { type: 'string', description: 'The issue key, such as DEMO-12.' },
      limit: { type: 'integer', description: 'The most candidates to list. Default 10.' },
      refresh: { type: 'boolean', description: 'Sync the mirrors now, even when they are fresh.' },
    },
    required: ['key'],
  },
  isDeferred: false,
}

/** The text that the `parent_candidates` tool returns to the model. */
export async function parentCandidatesTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string> {
  const key = typeof input.key === 'string' && input.key !== '' ? input.key : undefined
  if (key === undefined) throw new Error('parent_candidates needs the key of an issue, such as "DEMO-12"')
  const limit = typeof input.limit === 'number' && Number.isInteger(input.limit) && input.limit >= 1 ? input.limit : DEFAULT_LIMIT

  const corpus = await loadCorpus($, { refresh: input.refresh === true }, net)
  const issue = corpus.records.find(r => r.key === key) ?? (await liveIssue($, key, net))
  const found = rankParents(corpus.records, issue, limit)
  const byKey = new Map(corpus.records.map(r => [r.key, r]))
  const wanted = issue.level + 1

  const lines = [...corpus.header, `Issue: ${key}, ${issue.summary}`]
  if (found.total === 0) {
    lines.push(`No open issue sits at level ${wanted} in the mirrored projects.`)
  } else {
    lines.push(`Open issues at level ${wanted}: ${found.total}`)
    found.candidates.forEach((hit, i) => {
      const record = byKey.get(hit.id)!
      lines.push(
        `${i + 1}. ${hit.id} [${describe(record, corpus.now)}] similarity ${hit.similarity.toFixed(2)} (matched: ${hit.matched.join(', ')})`,
        `   ${record.summary}`,
      )
    })
  }
  const current = found.current
  if (current === null) lines.push('Current parent: none')
  else if (current.rank !== null) {
    lines.push(`Current parent: ${current.key}, rank ${current.rank} of ${found.total}, similarity ${current.similarity!.toFixed(2)}`)
  } else lines.push(`Current parent: ${current.key}, not ranked: ${current.why}`)
  return lines.join('\n')
}
