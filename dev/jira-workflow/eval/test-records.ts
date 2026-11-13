import type { MirrorRecord } from '../../../plugins/jira-workflow/hooks/lib/mirror'

/** A mirror record for a test. Level 0 is a story, level 1 an epic, and every field has a plain default. */
export const rec = (key: string, summary: string, o: Partial<MirrorRecord> = {}): MirrorRecord => ({
  key,
  project: key.slice(0, key.lastIndexOf('-')),
  type: 'Story',
  level: 0,
  status: 'To Do',
  category: 'new',
  resolution: null,
  resolved: null,
  summary,
  description: '',
  truncated: false,
  labels: [],
  parent: null,
  created: null,
  updated: null,
  ...o,
})

/** Two open epics with three stories each. The stories of one epic share their subject words. */
export const world = (): MirrorRecord[] => [
  rec('T-1', 'Payment gateway migration', { type: 'Epic', level: 1 }),
  rec('T-2', 'Dashboard redesign', { type: 'Epic', level: 1 }),
  rec('T-11', 'Migrate card payments to the new gateway', { parent: 'T-1' }),
  rec('T-12', 'Refund payments through the new gateway', { parent: 'T-1' }),
  rec('T-13', 'Retry gateway webhooks for payments', { parent: 'T-1' }),
  rec('T-21', 'Redesign dashboard charts', { parent: 'T-2' }),
  rec('T-22', 'Dashboard layout grid', { parent: 'T-2' }),
  rec('T-23', 'Dashboard dark theme', { parent: 'T-2' }),
]
