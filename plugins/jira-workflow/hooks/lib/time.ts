// Time for the mirror. A Jira timestamp ends in an offset such as `+0000`, which `Date.parse`
// may not read, so each stamp gets a colon in its offset first.

const HOUR_MS = 3_600_000
const DAY_MS = 86_400_000

/** The epoch milliseconds of a Jira timestamp, or `undefined` for a missing or unreadable one. */
export function epoch(stamp: string | null | undefined): number | undefined {
  if (typeof stamp !== 'string') return undefined
  const parsed = Date.parse(stamp.replace(/([+-]\d{2})(\d{2})$/, '$1:$2'))
  return Number.isNaN(parsed) ? undefined : parsed
}

/** An age in words: whole hours under 48 hours, whole days after. */
export function ageText(ms: number): string {
  const hours = Math.max(0, Math.floor(ms / HOUR_MS))
  return hours < 48 ? `${hours} h` : `${Math.floor(hours / 24)} d`
}

/** Whole days between a stamp and `now`, never below 0, or `undefined` when the stamp does not read. */
export function daysAgo(now: number, stamp: string | null | undefined): number | undefined {
  const at = epoch(stamp)
  return at === undefined ? undefined : Math.max(0, Math.floor((now - at) / DAY_MS))
}
