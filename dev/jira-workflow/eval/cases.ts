import type { MirrorRecord } from '../../../plugins/jira-workflow/hooks/lib/mirror'

// The cases of the eval. Each case hides a fact that the mirror already holds, then asks a
// ranking to find it again. The mirror is the answer key, so the eval needs no hand labels.

export type Skipped = Record<string, number>

/** An issue whose current parent the ranking must find among the open containers one level up. */
export type ParentCase = { issue: MirrorRecord; tags: string[] }

/** An issue whose text is the query, and the keys that a good ranking returns first. */
export type RelatedCase = { issue: MirrorRecord; relevant: ReadonlySet<string>; tags: string[] }

/** A case needs at least this many other children of its parent. */
export const MIN_SIBLINGS = 2

/** A description shorter than this holds no real text. */
const EMPTY_DESCRIPTION = 20

const tagsOf = (issue: MirrorRecord): string[] => [
  `level:${issue.level}`,
  issue.description.trim().length < EMPTY_DESCRIPTION ? 'desc:empty' : 'desc:text',
]

/** At most `n` items, evenly spaced, the same ones on every call. It keeps the order of the list. */
export function sampleEvenly<T>(items: readonly T[], n: number): T[] {
  if (n >= items.length) return [...items]
  return Array.from({ length: n }, (_, i) => items[Math.floor((i * items.length) / n)]!)
}

const bump = (skipped: Skipped, reason: string): void => {
  skipped[reason] = (skipped[reason] ?? 0) + 1
}

/**
 * Every issue that `parent_candidates` can answer for: its parent is in the mirror, is open, and sits one
 * level up. The tool never offers a closed container, so an issue with a closed parent has no
 * answer to find.
 */
export function parentCases(records: readonly MirrorRecord[]): { cases: ParentCase[]; skipped: Skipped } {
  const byKey = new Map(records.map(r => [r.key, r]))
  const cases: ParentCase[] = []
  const skipped: Skipped = {}
  for (const issue of records) {
    if (issue.level < 0) bump(skipped, 'sub-task')
    else if (issue.parent === null) bump(skipped, 'no parent')
    else {
      const parent = byKey.get(issue.parent)
      if (parent === undefined) bump(skipped, 'parent is not in the mirror')
      else if (parent.category === 'done') bump(skipped, 'parent is closed')
      else if (parent.level !== issue.level + 1) bump(skipped, 'parent is not one level up')
      else cases.push({ issue, tags: tagsOf(issue) })
    }
  }
  return { cases, skipped }
}

/**
 * A stand-in for "find the issue that covers the same work": the other children of one parent
 * share a subject. The parent itself is not relevant, and neither is any other issue.
 */
export function siblingCases(records: readonly MirrorRecord[]): { cases: RelatedCase[]; skipped: Skipped } {
  const children = new Map<string, string[]>()
  for (const r of records) {
    if (r.parent === null) continue
    const list = children.get(r.parent)
    if (list === undefined) children.set(r.parent, [r.key])
    else list.push(r.key)
  }
  const cases: RelatedCase[] = []
  const skipped: Skipped = {}
  for (const issue of records) {
    if (issue.parent === null) {
      bump(skipped, 'no parent')
      continue
    }
    const others = (children.get(issue.parent) ?? []).filter(key => key !== issue.key)
    if (others.length < MIN_SIBLINGS) bump(skipped, `fewer than ${MIN_SIBLINGS} other children`)
    else cases.push({ issue, relevant: new Set(others), tags: tagsOf(issue) })
  }
  return { cases, skipped }
}

/**
 * `pairs` holds `[duplicate, original]` keys. The relevant set of a duplicate is its original and
 * every other duplicate of that original, because each of them covers the same work.
 */
export function duplicateCases(
  records: readonly MirrorRecord[],
  pairs: readonly (readonly [string, string])[],
): { cases: RelatedCase[]; skipped: Skipped } {
  const byKey = new Map(records.map(r => [r.key, r]))
  const group = new Map<string, Set<string>>()
  for (const [dup, original] of pairs) {
    const set = group.get(original) ?? new Set([original])
    set.add(dup)
    group.set(original, set)
  }
  const cases: RelatedCase[] = []
  const skipped: Skipped = {}
  for (const [dup, original] of pairs) {
    const issue = byKey.get(dup)
    if (issue === undefined || !byKey.has(original)) {
      bump(skipped, 'a key is not in the mirror')
      continue
    }
    const relevant = new Set(group.get(original)!)
    relevant.delete(dup)
    cases.push({ issue, relevant, tags: tagsOf(issue) })
  }
  return { cases, skipped }
}
