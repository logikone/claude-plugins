import { expect, test } from 'bun:test'
import { evaluate } from './evaluate'
import { formatMisses, formatReport, formatSlices } from './report'
import { summarize } from './metrics'
import { rec, world } from './test-records'
import { QUERY_TERMS } from '../../../plugins/jira-workflow/hooks/lib/parents'
import { bm25, termsVariant } from './variants'

const run = (pairs: [string, string][] = []) => evaluate(bm25, world(), { pairs })
const row = (result: ReturnType<typeof run>, label: string) => result.rows.find(r => r.label === label)!
const ranks = (result: ReturnType<typeof run>, label: string) => row(result, label).outcomes.map(o => o.rank)

test('the bm25 variant finds the parent of every story in the small world', () => {
  expect(ranks(run(), 'parent')).toEqual([1, 1, 1, 1, 1, 1])
})

test('the bm25 variant puts a sibling in the top 3 for every story, by summary and by full text', () => {
  const result = run()
  for (const label of ['sibling:summary', 'sibling:full']) {
    expect(summarize(ranks(result, label)).hit[3]).toBe(1)
  }
})

test('the rows hold the duplicate task only when pairs are given', () => {
  expect(run().rows.map(r => r.label)).toEqual(['parent', 'sibling:summary', 'sibling:full'])
  const withPairs = run([['T-12', 'T-11']])
  expect(withPairs.rows.map(r => r.label)).toEqual([
    'parent',
    'sibling:summary',
    'sibling:full',
    'duplicate:summary',
    'duplicate:full',
  ])
  expect(ranks(withPairs, 'duplicate:summary')).toEqual([expect.any(Number)])
})

test('an outcome carries the expected keys, so a miss can be shown', () => {
  expect(row(run(), 'parent').outcomes[0]).toMatchObject({ key: 'T-11', expected: ['T-1'] })
})

test('skipped counts come back per task', () => {
  expect(run().skipped.parent).toEqual({ 'no parent': 2 })
})

test('the ranking leaves the issue out, so a story never finds itself as its own sibling', () => {
  const records = [...world(), rec('T-30', 'Migrate card payments to the new gateway', { parent: 'T-1' })]
  const result = evaluate(bm25, records, { pairs: [] })
  const outcome = row(result, 'sibling:summary').outcomes.find(o => o.key === 'T-11')!
  // T-30 has the same text as T-11 and is its sibling, so it ranks first, and T-11 is not in the list.
  expect(outcome.rank).toBe(1)
})

test('formatReport shows each row with its count, hit rates, and reciprocal rank', () => {
  const text = formatReport('bm25', 'DEMO: 8 issues', run())
  expect(text).toContain('variant bm25')
  expect(text).toContain('DEMO: 8 issues')
  expect(text).toMatch(/parent\s+6\s+100%\s+100%\s+100%\s+100%\s+1\.00\s+0/)
  expect(text).toContain('Skipped')
  expect(text).toContain('no parent 2')
})

test('formatSlices shows a line for each tag of each row', () => {
  const text = formatSlices(run())
  expect(text).toContain('level:0')
  expect(text).toContain('desc:empty')
})

test('formatMisses shows a case that missed, with its expected issue', () => {
  const records = [
    rec('T-1', 'Payment gateway', { level: 1 }),
    rec('T-2', 'Unrelated epic about dashboards', { level: 1 }),
    rec('T-3', 'Zebra quokka', { parent: 'T-1' }),
  ]
  const result = evaluate(bm25, records, { pairs: [] })
  const text = formatMisses(result, new Map(records.map(r => [r.key, r])), 5)
  expect(text).toContain('T-3')
  expect(text).toContain('Zebra quokka')
  expect(text).toContain('expected T-1')
  expect(text).toContain('Payment gateway')
})

test('a sample cuts every row to that many cases', () => {
  const result = evaluate(bm25, world(), { pairs: [], sample: 2 })
  expect(result.rows.map(r => r.outcomes.length)).toEqual([2, 2, 2])
})

// A story whose description has 30 rare words, each in one other issue, and a topical word that ten issues share.
// The shipped cap keeps the 24 rarest terms, so the topical word that names its parent drops out.
const crowded = () => {
  const rare = Array.from({ length: 30 }, (_, i) => `rareword${i}`).join(' ')
  return [
    rec('C-1', 'Quanta process updates', { level: 1 }),
    rec('C-2', 'Unrelated epic', { level: 1 }),
    rec('C-10', 'Quanta incident states', { parent: 'C-1', description: rare }),
    rec('C-11', 'Notes', { description: rare }),
    ...Array.from({ length: 9 }, (_, i) => rec(`C-${20 + i}`, `Quanta task ${i}`)),
  ]
}

test('termsVariant ranks as the shipped tools do: parent_candidates with its cap, similar_issues with 24', () => {
  const issue = crowded().find(r => r.key === 'C-10')!
  expect(termsVariant(QUERY_TERMS).parentRank(crowded(), issue)).toBe(bm25.parentRank(crowded(), issue))
  for (const query of ['Notes', 'Quanta incident states', 'Quanta task 3']) {
    expect(termsVariant(24).similar(crowded(), query, 'C-10')).toEqual(bm25.similar(crowded(), query, 'C-10'))
  }
  const records = world()
  for (const issue of records.filter(r => r.parent !== null)) {
    expect(termsVariant(QUERY_TERMS).parentRank(records, issue)).toBe(bm25.parentRank(records, issue))
  }
})

test('the cap of 24, which parent_candidates had before, misses a parent that the shipped cap finds', () => {
  const issue = crowded().find(r => r.key === 'C-10')!
  expect(termsVariant(24).parentRank(crowded(), issue)).toBeNull()
  expect(bm25.parentRank(crowded(), issue)).toBe(1)
})

test('tasks cuts the rows to the named tasks', () => {
  const only = evaluate(bm25, world(), { pairs: [['T-12', 'T-11']], tasks: ['duplicate'] })
  expect(only.rows.map(r => r.label)).toEqual(['duplicate:summary', 'duplicate:full'])
  expect(Object.keys(only.skipped)).toEqual(['duplicate'])
  expect(evaluate(bm25, world(), { pairs: [], tasks: ['parent'] }).rows.map(r => r.label)).toEqual(['parent'])
})

test('the duplicate task without pairs is an error, never an empty row', () => {
  expect(() => evaluate(bm25, world(), { pairs: [], tasks: ['duplicate'] })).toThrow('--pairs')
})
