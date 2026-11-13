import type { MirrorRecord } from '../../../plugins/jira-workflow/hooks/lib/mirror'
import { duplicateCases, parentCases, sampleEvenly, siblingCases } from './cases'
import type { RelatedCase, Skipped } from './cases'
import { firstRank } from './metrics'
import type { Variant } from './variants'

export type Outcome = { key: string; rank: number | null; tags: string[]; expected: string[] }
export type Row = { label: string; task: string; outcomes: Outcome[] }
export type Result = { rows: Row[]; skipped: Record<string, Skipped> }

/** The two ways to build a query from an issue: the drafted summary alone, and the whole text that a query by key uses. */
const QUERIES: Record<string, (issue: MirrorRecord) => string> = {
  summary: issue => issue.summary,
  full: issue => `${issue.summary}\n${issue.description}`,
}

/**
 * Score a variant on every case that the mirror yields. `pairs` are `[duplicate, original]` keys. With no
 * pairs the duplicate task has no rows. `sample` cuts each task to that many evenly spaced cases, for a
 * quick run. `tasks` names the tasks to score (parent, sibling, duplicate), and an empty or absent list
 * means every task that has data. `onProgress` gets the count of cases done and the count in all.
 */
export function evaluate(
  variant: Variant,
  records: readonly MirrorRecord[],
  input: { pairs: readonly (readonly [string, string])[]; sample?: number; tasks?: readonly string[] },
  onProgress: (done: number, total: number) => void = () => {},
): Result {
  const wants = (task: string): boolean => input.tasks === undefined || input.tasks.length === 0 || input.tasks.includes(task)
  if (input.pairs.length === 0 && input.tasks?.includes('duplicate')) throw new Error('the duplicate task needs --pairs')
  const cut = <T>(cases: T[]): T[] => (input.sample === undefined ? cases : sampleEvenly(cases, input.sample))
  const parent = wants('parent') ? parentCases(records) : undefined
  const sibling = wants('sibling') ? siblingCases(records) : undefined
  const duplicate = input.pairs.length > 0 && wants('duplicate') ? duplicateCases(records, input.pairs) : undefined
  const parentList = cut(parent?.cases ?? [])

  const related: { task: string; cases: RelatedCase[] }[] = []
  if (sibling !== undefined) related.push({ task: 'sibling', cases: cut(sibling.cases) })
  if (duplicate !== undefined) related.push({ task: 'duplicate', cases: cut(duplicate.cases) })
  const total = parentList.length + related.reduce((n, r) => n + r.cases.length * Object.keys(QUERIES).length, 0)
  let done = 0
  const tick = () => onProgress(++done, total)

  const rows: Row[] = []
  if (parent !== undefined) {
    rows.push({
      label: 'parent',
      task: 'parent',
      outcomes: parentList.map(c => {
        const rank = variant.parentRank(records, c.issue)
        tick()
        return { key: c.issue.key, rank, tags: c.tags, expected: c.issue.parent === null ? [] : [c.issue.parent] }
      }),
    })
  }
  for (const { task, cases } of related) {
    for (const [mode, queryOf] of Object.entries(QUERIES)) {
      rows.push({
        label: `${task}:${mode}`,
        task,
        outcomes: cases.map(c => {
          const order = variant.similar(records, queryOf(c.issue), c.issue.key)
          tick()
          return { key: c.issue.key, rank: firstRank(order, c.relevant), tags: c.tags, expected: [...c.relevant] }
        }),
      })
    }
  }
  const skipped: Record<string, Skipped> = {}
  if (parent !== undefined) skipped.parent = parent.skipped
  if (sibling !== undefined) skipped.sibling = sibling.skipped
  if (duplicate !== undefined) skipped.duplicate = duplicate.skipped
  return { rows, skipped }
}
