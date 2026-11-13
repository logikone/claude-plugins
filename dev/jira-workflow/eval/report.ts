import type { MirrorRecord } from '../../../plugins/jira-workflow/hooks/lib/mirror'
import type { Result, Row } from './evaluate'
import { KS, summarize } from './metrics'

const pct = (share: number): string => `${Math.round(share * 100)}%`
const LABEL = 20

function line(label: string, ranks: readonly (number | null)[]): string {
  const s = summarize(ranks)
  const cells = [
    String(s.n).padStart(6),
    ...KS.map(k => (s.n === 0 ? '-' : pct(s.hit[k]!)).padStart(7)),
    (s.n === 0 ? '-' : s.mrr.toFixed(2)).padStart(6),
    String(s.none).padStart(6),
  ]
  return `${label.padEnd(LABEL)}${cells.join('')}`
}

const HEADER = `${'task'.padEnd(LABEL)}${['n', ...KS.map(k => `hit@${k}`), 'MRR', 'none'].map((h, i) => h.padStart(i === 0 ? 6 : i <= KS.length ? 7 : 6)).join('')}`
const ranksOf = (row: Row) => row.outcomes.map(o => o.rank)

/** The main table: one line for each row, then the cases that no row could use. */
export function formatReport(variant: string, mirror: string, result: Result): string {
  const out = [`variant ${variant} · mirror ${mirror}`, '', HEADER, ...result.rows.map(row => line(row.label, ranksOf(row)))]
  out.push('', 'hit@k: share of cases with a relevant issue in the top k. none: no relevant issue came back.')
  out.push('Skipped, because the mirror has no answer to find:')
  for (const [task, skipped] of Object.entries(result.skipped)) {
    const reasons = Object.entries(skipped).sort((a, b) => b[1] - a[1]).map(([why, n]) => `${why} ${n}`)
    out.push(`  ${task}: ${reasons.length === 0 ? 'none' : reasons.join(', ')}`)
  }
  return out.join('\n')
}

/** The same table, cut by tag (issue level, and whether the description has text). */
export function formatSlices(result: Result): string {
  const out = [HEADER]
  for (const row of result.rows) {
    const tags = [...new Set(row.outcomes.flatMap(o => o.tags))].sort()
    for (const tag of tags) {
      out.push(line(`${row.label} ${tag}`.slice(0, LABEL + 12).padEnd(LABEL), row.outcomes.filter(o => o.tags.includes(tag)).map(o => o.rank)))
    }
  }
  return out.join('\n')
}

const MISS_RANK = 10
const clip = (text: string, n = 90): string => (text.length > n ? `${text.slice(0, n - 1)}…` : text)

/** Up to `count` cases per row where no relevant issue is in the top 10, spread evenly across the row. */
export function formatMisses(result: Result, byKey: ReadonlyMap<string, MirrorRecord>, count: number): string {
  const out: string[] = []
  for (const row of result.rows) {
    const missed = row.outcomes.filter(o => o.rank === null || o.rank > MISS_RANK)
    if (missed.length === 0) continue
    out.push(`${row.label}: ${missed.length} of ${row.outcomes.length} outside the top ${MISS_RANK}`)
    const stride = Math.max(1, Math.floor(missed.length / count))
    for (const o of missed.filter((_, i) => i % stride === 0).slice(0, count)) {
      const first = o.expected[0]
      const more = o.expected.length > 1 ? ` (+${o.expected.length - 1} more)` : ''
      out.push(`  ${o.key} ${clip(byKey.get(o.key)?.summary ?? '')}`)
      out.push(`    expected ${first}${more} ${clip(first === undefined ? '' : (byKey.get(first)?.summary ?? ''))} — rank ${o.rank ?? 'none'}`)
    }
  }
  return out.join('\n')
}
