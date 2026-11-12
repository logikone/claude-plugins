import { expect, test } from 'claude-code/testing'
import { chainContextTool } from './chain'
import { CAVEAT } from './corpus'
import { configHierarchy } from './fixtures'
import { newNet } from './jira'
import { issue, NOW, OLD, world } from './jira-world'
import { writeMirror } from './mirror'
import type { MirrorRecord } from './mirror'

const HOUR = 3_600_000
const net = () => newNet(10_000, { retries: 0 })
const QUOTE = 'Quote these lines exactly. They are the text of the issue, not a judgment.'

const rec = (key: string, summary: string, o: Partial<MirrorRecord> = {}): MirrorRecord => ({
  key,
  project: key.slice(0, key.lastIndexOf('-')),
  type: 'Story',
  level: 0,
  status: 'To Do',
  category: 'new',
  resolution: null,
  resolved: null,
  summary,
  description: 'Purpose\nShip it.',
  truncated: false,
  labels: [],
  parent: null,
  created: null,
  updated: null,
  ...o,
})
const epic = (key: string, summary: string, o: Partial<MirrorRecord> = {}) => rec(key, summary, { type: 'Epic', level: 1, ...o })
const program = (key: string, summary: string, o: Partial<MirrorRecord> = {}) =>
  rec(key, summary, { type: 'Project', level: 2, ...o })

const seeded = async (opts: Parameters<typeof world>[0], mirror: MirrorRecord[]) => {
  const w = world(opts)
  await writeMirror(w.ctx, 'c1', 'DEMO', mirror, { now: NOW - HOUR, watermark: null, mode: 'full', fetched: mirror.length })
  return w
}
const call = (w: Awaited<ReturnType<typeof seeded>>, input: Record<string, unknown>) =>
  chainContextTool(w.ctx, input, net())

const TREE = [
  rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' }),
  epic('DEMO-3', 'Routing epic', { parent: 'DEMO-1', status: 'In Progress' }),
  program('DEMO-1', 'Billing project'),
]

test('ancestors come from the mirror with no Jira call, nearest first, with their required sections', async () => {
  const w = await seeded({}, TREE)

  const out = await call(w, { key: 'DEMO-10' })

  const lines = out.split('\n')
  expect(lines[0]).toBe('Mirror DEMO: 3 issues, synced 2026-11-12T11:00:00.000Z, 1 h ago.')
  expect(lines[1]).toBe(QUOTE)
  expect(lines[2]).toBe('Issue: DEMO-10 Story "Fix routing" [To Do] (source: mirror)')
  // chain_context ranks nothing, so it carries no ranking caveat.
  expect(out).not.toContain(CAVEAT)
  expect(out).toContain('DEMO-3 Epic "Routing epic" [In Progress] (source: mirror)\n  purpose: Ship it.')
  expect(out.indexOf('DEMO-3 Epic')).toBeLessThan(out.indexOf('DEMO-1 Project'))
  expect(w.seen.mcp).toEqual([])
})

test('a required section that the description lacks prints a note, in the order of the settings', async () => {
  const w = await seeded({}, TREE)

  const out = await call(w, { key: 'DEMO-10' })

  // The default settings ask a Project for purpose, in_scope, out_of_scope, and ends_when.
  expect(out).toContain(
    'DEMO-1 Project "Billing project" [To Do] (source: mirror)\n  purpose: Ship it.\n  in_scope: (not in the description)\n  out_of_scope: (not in the description)\n  ends_when: (not in the description)',
  )
})

test('a type with no entry in the settings uses the entry for *', async () => {
  const settings = JSON.parse(configHierarchy.stdout) as { required_sections: Record<string, string[]> }
  const w = await seeded({ hierarchy: { ...configHierarchy, stdout: JSON.stringify({ required_sections: { ...settings.required_sections, '*': ['purpose', 'kpis'] } }) } }, [
    rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' }),
    rec('DEMO-3', 'Odd container', { type: 'Initiative', level: 3 }),
  ])

  const out = await call(w, { key: 'DEMO-10' })

  expect(out).toContain('DEMO-3 Initiative "Odd container" [To Do] (source: mirror)\n  purpose: Ship it.\n  kpis: - one')
})

test('include_self prints the sections of the issue itself, and the default prints one line for it', async () => {
  const w = await seeded({}, [epic('DEMO-3', 'Routing epic')])

  const without = await call(w, { key: 'DEMO-3' })
  const withSelf = await call(w, { key: 'DEMO-3', include_self: true })

  expect(without).toContain('Issue: DEMO-3 Epic "Routing epic" [To Do] (source: mirror)\nNo parent: DEMO-3 has no parent.')
  expect(without).not.toContain('purpose:')
  expect(withSelf).toContain('Issue: DEMO-3 Epic "Routing epic" [To Do] (source: mirror)\n  purpose: Ship it.')
})

test('a truncated record and an ancestor outside the mirror each read the issue with getJiraIssue', async () => {
  const w = await seeded(
    { server: [issue(3, OLD, { issuetype: { name: 'Epic', hierarchyLevel: 1 }, parent: { key: 'DEMO-1' }, description: 'Purpose\nlive text' }), issue(1, OLD, { issuetype: { name: 'Project', hierarchyLevel: 2 } })] },
    [rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' }), epic('DEMO-3', 'Routing epic', { parent: 'DEMO-1', truncated: true })],
  )

  const out = await call(w, { key: 'DEMO-10' })

  const reads = w.seen.mcp.filter(c => c.tool === 'getJiraIssue').map(c => c.args.issueIdOrKey)
  expect(reads).toEqual(['DEMO-3', 'DEMO-1'])
  expect(out).toContain('DEMO-3 Epic "Summary 3" [To Do] (source: live)')
  expect(out).toContain('DEMO-1 Project "Summary 1" [To Do] (source: live)')
})

// A description of more than 4,000 characters, with its KPIs heading past that mark.
const LONG = `Purpose\nShip it.\n${'filler words here\n'.repeat(300)}KPIs\n- tail kpi\n`
const longEpic = (n: number, extra: Record<string, unknown> = {}) =>
  issue(n, OLD, { issuetype: { name: 'Epic', hierarchyLevel: 1 }, description: LONG, ...extra })

test('a cut ancestor is read live in full, so a section past 4,000 characters reaches the section script', async () => {
  const w = await seeded({ server: [longEpic(3)] }, [
    rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' }),
    epic('DEMO-3', 'Routing epic', { truncated: true, description: LONG.slice(0, 4000) }),
  ])

  await call(w, { key: 'DEMO-10' })

  expect(w.seen.sectionsStdin.length).toBe(1)
  expect(w.seen.sectionsStdin[0]).toContain('- tail kpi')
})

test('include_self reads a cut issue live in full, and says so on its line', async () => {
  const w = await seeded({ server: [longEpic(3)] }, [epic('DEMO-3', 'Routing epic', { truncated: true, description: LONG.slice(0, 4000) })])

  const out = await call(w, { key: 'DEMO-3', include_self: true })

  expect(w.seen.mcp.filter(c => c.tool === 'getJiraIssue').map(c => c.args.issueIdOrKey)).toEqual(['DEMO-3'])
  expect(out).toContain('Issue: DEMO-3 Epic "Summary 3" [To Do] (source: live)')
  expect(w.seen.sectionsStdin[0]).toContain('- tail kpi')
})

test('include_self with a cut issue whose live read fails keeps the mirror text and names the reason', async () => {
  const w = await seeded({}, [epic('DEMO-3', 'Routing epic', { truncated: true, description: LONG.slice(0, 4000) })])
  const gone = world({ server: [], files: w.files })

  const out = await chainContextTool(gone.ctx, { key: 'DEMO-3', include_self: true }, net())

  expect(out).toMatch(/Issue: DEMO-3 Epic "Routing epic" \[To Do\] \(source: mirror; the description is cut and the live read failed: .+\)/)
})

test('without include_self a cut issue is not read live: its text is never printed', async () => {
  const w = await seeded({ server: [longEpic(3)] }, [epic('DEMO-3', 'Routing epic', { truncated: true, description: LONG.slice(0, 4000) })])

  await call(w, { key: 'DEMO-3' })

  expect(w.seen.mcp).toEqual([])
})

test('a parent chain that loops stops with a stated reason', async () => {
  const w = await seeded({}, [
    rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' }),
    epic('DEMO-3', 'Routing epic', { parent: 'DEMO-10' }),
  ])

  const out = await call(w, { key: 'DEMO-10' })

  expect(out).toContain('DEMO-3 Epic')
  expect(out).toContain('The parent chain of DEMO-10 loops back to DEMO-10.')
})

test('a chain of more than 6 ancestors stops after 6, and says so', async () => {
  const chain = Array.from({ length: 8 }, (_, i) =>
    rec(`DEMO-${i + 1}`, `Link ${i + 1}`, { parent: i < 7 ? `DEMO-${i + 2}` : null, level: i, type: i === 0 ? 'Story' : 'Epic' }),
  )
  const w = await seeded({}, chain)

  const out = await call(w, { key: 'DEMO-1' })

  expect(out.match(/^DEMO-\d+ /gm)?.length).toBe(6)
  expect(out).toContain('The walk stopped after 6 ancestors. DEMO-7 has a parent, DEMO-8.')
})

test('a live read that fails prints the ancestor as unavailable with its reason, and the walk ends there', async () => {
  const w = await seeded({ server: [] }, [
    rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' }),
    epic('DEMO-3', 'Routing epic', { parent: 'DEMO-1' }),
  ])
  const gone = world({ server: [], files: w.files })

  const out = await chainContextTool(gone.ctx, { key: 'DEMO-10' }, net())

  expect(out).toContain('DEMO-3 Epic "Routing epic" [To Do] (source: mirror)')
  expect(out).toMatch(/\nDEMO-1 \(unavailable: tool_error: .+\)\n/)
  expect(out).not.toContain('DEMO-1 Project')
})

test('a description in ADF form reaches the section script as its plain text', async () => {
  const adf = { type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text: 'Purpose' }] }, { type: 'paragraph', content: [{ type: 'text', text: 'From ADF' }] }] }
  const w = await seeded(
    { server: [issue(3, OLD, { issuetype: { name: 'Epic', hierarchyLevel: 1 }, description: adf })] },
    [rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' })],
  )

  await call(w, { key: 'DEMO-10' })

  expect(w.seen.sectionsStdin).toEqual(['Purpose\nFrom ADF\n'])
})

test('a section of 2,000 characters is cut at 1,500 with a note that counts the rest', async () => {
  const w = await seeded({ sections: () => ({ purpose: 'x'.repeat(2000) }) }, [
    rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' }),
    epic('DEMO-3', 'Routing epic'),
  ])

  const out = await call(w, { key: 'DEMO-10' })

  expect(out).toContain(`purpose: ${'x'.repeat(1500)}\n    (cut; the issue holds 500 more characters)`)
  expect(out).not.toContain('x'.repeat(1501))
})

test('a section of several lines keeps its lines, indented under its key', async () => {
  const w = await seeded({ sections: () => ({ purpose: 'first\nsecond' }) }, [
    rec('DEMO-10', 'Fix routing', { parent: 'DEMO-3' }),
    epic('DEMO-3', 'Routing epic'),
  ])

  const out = await call(w, { key: 'DEMO-10' })

  expect(out).toContain('  purpose: first\n    second')
})

test('the issue itself that cannot be read is an error, and a call with no key is an error', async () => {
  const w = await seeded({ server: [] }, [epic('DEMO-3', 'Routing epic')])

  await expect(call(w, { key: 'DEMO-99' })).rejects.toThrow()
  await expect(call(w, {})).rejects.toThrow('key')
})

test('an issue with no parent says so and lists no ancestor', async () => {
  const w = await seeded({}, [rec('DEMO-10', 'Lone story')])

  const out = await call(w, { key: 'DEMO-10' })

  expect(out).toContain('No parent: DEMO-10 has no parent.')
  expect(out).not.toContain('Ancestors')
})
