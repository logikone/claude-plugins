import { expect, test } from 'bun:test'
import { firstRank, summarize } from './metrics'

test('firstRank gives the 1-based place of the first relevant key', () => {
  expect(firstRank(['A', 'B', 'C'], new Set(['C', 'B']))).toBe(2)
})

test('firstRank gives null when no relevant key came back', () => {
  expect(firstRank(['A', 'B'], new Set(['Z']))).toBeNull()
  expect(firstRank([], new Set(['Z']))).toBeNull()
})

test('summarize counts a hit at k for each rank of k or better', () => {
  const s = summarize([1, 2, 5, 11, null], [1, 3, 5, 10])
  expect(s.n).toBe(5)
  expect(s.hit).toEqual({ 1: 0.2, 3: 0.4, 5: 0.6, 10: 0.6 })
})

test('summarize averages the reciprocal rank and counts a null as zero', () => {
  const s = summarize([1, 2, null, null], [1])
  expect(s.mrr).toBeCloseTo((1 + 0.5) / 4)
  expect(s.none).toBe(2)
})

test('summarize of no cases reports n 0 and no NaN', () => {
  const s = summarize([], [1, 3])
  expect(s.n).toBe(0)
  expect(s.hit).toEqual({ 1: 0, 3: 0 })
  expect(s.mrr).toBe(0)
})
