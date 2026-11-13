// Retrieval metrics. A rank is 1-based. A null rank means the answer never came back.

export type Ranks = readonly (number | null)[]

/** The cut-offs that the report shows. 8 and 10 are the default limits of the two tools. */
export const KS: readonly number[] = [1, 3, 5, 10]

export type Summary = {
  n: number
  /** k -> share of cases whose first relevant answer sits at rank k or better. */
  hit: Record<number, number>
  /** Mean reciprocal rank. A null rank counts as zero. */
  mrr: number
  /** The number of cases where no relevant answer came back at all. */
  none: number
}

/** The 1-based place of the first relevant key in an ordered list, or null when none is there. */
export function firstRank(order: readonly string[], relevant: ReadonlySet<string>): number | null {
  const at = order.findIndex(key => relevant.has(key))
  return at < 0 ? null : at + 1
}

export function summarize(ranks: Ranks, ks: readonly number[] = KS): Summary {
  const n = ranks.length
  const hit: Record<number, number> = {}
  for (const k of ks) hit[k] = n === 0 ? 0 : ranks.filter(r => r !== null && r <= k).length / n
  const mrr = n === 0 ? 0 : ranks.reduce<number>((sum, r) => sum + (r === null ? 0 : 1 / r), 0) / n
  return { n, hit, mrr, none: ranks.filter(r => r === null).length }
}
