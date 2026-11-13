import { expect, test } from 'bun:test'
import { duplicateCases, parentCases, sampleEvenly, siblingCases } from './cases'
import { rec, world } from './test-records'

test('parentCases takes an issue whose parent is an open container one level up', () => {
  const { cases, skipped } = parentCases(world())
  expect(cases.map(c => c.issue.key)).toEqual(['T-11', 'T-12', 'T-13', 'T-21', 'T-22', 'T-23'])
  expect(skipped).toEqual({ 'no parent': 2 })
})

test('parentCases skips a closed parent, a missing parent, a wrong level, and a sub-task, and says why', () => {
  const records = [
    rec('T-1', 'Closed epic', { level: 1, category: 'done' }),
    rec('T-2', 'Open task', { level: 0 }),
    rec('T-3', 'Open epic', { level: 1 }),
    rec('T-10', 'Child of closed', { parent: 'T-1' }),
    rec('T-11', 'Child of a missing issue', { parent: 'X-9' }),
    rec('T-12', 'Child of a same-level issue', { parent: 'T-2' }),
    rec('T-13', 'Sub-task', { level: -1, parent: 'T-3' }),
    rec('T-14', 'Good child', { parent: 'T-3' }),
  ]
  const { cases, skipped } = parentCases(records)
  expect(cases.map(c => c.issue.key)).toEqual(['T-14'])
  expect(skipped).toEqual({
    'no parent': 3,
    'parent is closed': 1,
    'parent is not in the mirror': 1,
    'parent is not one level up': 1,
    'sub-task': 1,
  })
})

test('parentCases tags the level and whether the description has text', () => {
  const records = [
    rec('T-1', 'Epic', { level: 1 }),
    rec('T-2', 'Has text', { parent: 'T-1', description: 'A description with real words in it.' }),
    rec('T-3', 'Has none', { parent: 'T-1', description: ' ' }),
  ]
  const { cases } = parentCases(records)
  expect(cases.map(c => c.tags)).toEqual([
    ['level:0', 'desc:text'],
    ['level:0', 'desc:empty'],
  ])
})

test('siblingCases makes the other children of the parent the relevant set', () => {
  const { cases } = siblingCases(world())
  const first = cases.find(c => c.issue.key === 'T-11')!
  expect([...first.relevant].sort()).toEqual(['T-12', 'T-13'])
})

test('siblingCases needs two other children, and skips an issue with fewer', () => {
  const records = [
    rec('T-1', 'Epic', { level: 1 }),
    rec('T-2', 'Only child', { parent: 'T-1' }),
    rec('T-3', 'Orphan'),
    rec('T-4', 'One of two', { parent: 'T-5' }),
    rec('T-6', 'Two of two', { parent: 'T-5' }),
  ]
  const { cases, skipped } = siblingCases(records)
  expect(cases).toEqual([])
  expect(skipped).toEqual({ 'no parent': 2, 'fewer than 2 other children': 3 })
})

test('duplicateCases makes the original, and the other duplicates of it, the relevant set', () => {
  const records = [rec('T-1', 'Original'), rec('T-2', 'Dup one'), rec('T-3', 'Dup two')]
  const { cases } = duplicateCases(records, [
    ['T-2', 'T-1'],
    ['T-3', 'T-1'],
  ])
  expect(cases.map(c => [c.issue.key, [...c.relevant].sort()])).toEqual([
    ['T-2', ['T-1', 'T-3']],
    ['T-3', ['T-1', 'T-2']],
  ])
})

test('duplicateCases skips a pair with a key that is not in the mirror', () => {
  const { cases, skipped } = duplicateCases([rec('T-1', 'Original'), rec('T-2', 'Dup')], [
    ['T-2', 'T-1'],
    ['T-9', 'T-1'],
    ['T-2', 'X-1'],
  ])
  expect(cases.map(c => c.issue.key)).toEqual(['T-2'])
  expect(skipped).toEqual({ 'a key is not in the mirror': 2 })
})

test('sampleEvenly keeps every item when the sample is not smaller than the list', () => {
  expect(sampleEvenly([1, 2, 3], 3)).toEqual([1, 2, 3])
  expect(sampleEvenly([1, 2, 3], 10)).toEqual([1, 2, 3])
})

test('sampleEvenly takes the same evenly spaced items on every call', () => {
  const items = Array.from({ length: 10 }, (_, i) => i + 1)
  expect(sampleEvenly(items, 3)).toEqual([1, 4, 7])
  expect(sampleEvenly(items, 3)).toEqual([1, 4, 7])
})
