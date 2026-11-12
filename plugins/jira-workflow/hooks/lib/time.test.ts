import { expect, test } from 'claude-code/testing'
import { ageText, daysAgo, epoch } from './time'

test('epoch reads a Jira timestamp with an offset of +0000, +02:00, or Z', () => {
  const at = Date.UTC(2026, 10, 10, 8, 0, 0)

  expect(epoch('2026-11-10T08:00:00.000+0000')).toBe(at)
  expect(epoch('2026-11-10T10:00:00.000+02:00')).toBe(at)
  expect(epoch('2026-11-10T08:00:00.000Z')).toBe(at)
  expect(epoch('2026-11-10T01:00:00.000-0700')).toBe(at)
})

test('epoch gives undefined for null, undefined, and text that is not a date', () => {
  expect(epoch(null)).toBeUndefined()
  expect(epoch(undefined)).toBeUndefined()
  expect(epoch('soon')).toBeUndefined()
})

test('ageText counts whole hours under 48 and whole days after, and never goes below 0', () => {
  const hour = 3_600_000
  expect(ageText(0)).toBe('0 h')
  expect(ageText(90 * 60_000)).toBe('1 h')
  expect(ageText(47 * hour)).toBe('47 h')
  expect(ageText(48 * hour)).toBe('2 d')
  expect(ageText(100 * hour)).toBe('4 d')
  expect(ageText(-5 * hour)).toBe('0 h')
})

test('daysAgo counts whole days, never goes below 0, and gives undefined for a bad stamp', () => {
  const now = Date.UTC(2026, 10, 12, 12, 0, 0)

  expect(daysAgo(now, '2026-11-09T13:00:00.000+0000')).toBe(2)
  expect(daysAgo(now, '2026-11-13T00:00:00.000+0000')).toBe(0)
  expect(daysAgo(now, null)).toBeUndefined()
})
