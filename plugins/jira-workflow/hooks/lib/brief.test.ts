import { expect, test } from 'claude-code/testing'
import { acceptanceOf, formatBrief, issueBriefTool } from './brief'
import { ran, scriptArgv } from './fake-ctx'
import { newNet } from './jira'
import { NOW, world } from './jira-world'
import type { BriefOptions, Roles } from './brief'

const roles = { points: { id: 'customfield_901', name: 'Estimate' }, sprint: { id: 'customfield_902' } }
const raw = '/tmp/example/DEMO-12.json'
const defaults: BriefOptions = { description: 'cut', comments: false, subtasks: false }

function brief(fields: Record<string, unknown>, options: Partial<BriefOptions> = {}, cached: Roles = roles, acceptance?: string) {
  const node = {
    key: 'DEMO-12',
    fields: { issuetype: { name: 'Story' }, summary: 'Fix routing', status: { name: 'In Progress' }, ...fields },
  }
  return formatBrief(node, cached, { acceptance }, raw, { ...defaults, ...options })
}

const adf = (text: string) => ({
  type: 'doc', content: [{ type: 'paragraph', content: [{ type: 'text', text }] }],
})
const related = (key: string, summary: string) => ({ key, fields: { summary, status: { name: 'Done' } } })
const relation = { outward: 'blocks', inward: 'is blocked by' }
const links = [
  { type: relation, outwardIssue: related('DEMO-9', 'summary') },
  { type: relation, inwardIssue: related('DEMO-7', 'Check paths') },
]

test('the first line carries the key, type, summary, and status', () => {
  expect(brief({}).split('\n')[0]).toBe('DEMO-12 Story "Fix routing" [In Progress]')
})

test('the status category uses the key even when the status has another name', () => {
  for (const key of ['new', 'indeterminate', 'done']) {
    const fields = { status: { name: 'Custom status', statusCategory: { key } } }
    expect(brief(fields).split('\n')).toContain(`Status category: ${key}`)
  }
})

test('the hierarchy level includes containers, leaves, and subtasks', () => {
  for (const hierarchyLevel of [1, 0, -1]) {
    const fields = { issuetype: { hierarchyLevel } }
    expect(brief(fields).split('\n')).toContain(`Hierarchy level: ${hierarchyLevel}`)
  }
})

test('a status without a category prints not set', () => {
  expect(brief({ status: { name: 'Closed' } }).split('\n')).toContain('Status category: not set')
})

test('a string hierarchy level prints not set', () => {
  expect(brief({ issuetype: { hierarchyLevel: '1' } }).split('\n')).toContain('Hierarchy level: not set')
})

test('a missing assignee prints unassigned', () => {
  expect(brief({}).split('\n')).toContain('Assignee: unassigned')
})

test('a missing parent prints none', () => {
  expect(brief({}).split('\n')).toContain('Parent: none')
})

test('points print as a value, as not set, or as not fetched', () => {
  expect(brief({ customfield_901: 5 }).split('\n')).toContain('Points: 5')
  expect(brief({ customfield_901: { id: '31', value: 'M' } }).split('\n')).toContain('Points: M')
  expect(brief({}).split('\n')).toContain('Points: not set')
  expect(brief({}, {}, { ...roles, points: 'unresolved' }).split('\n')).toContain('Points: not fetched (role not cached; run jira-setup)')
  const fields = { customFields: { Estimate: { id: 'customfield_905', value: 8 }, Size: { id: 'customfield_901', value: 0 } } }
  expect(brief(fields).split('\n')).toContain('Points: 0')
  expect(brief(fields, {}, { points: null, sprint: null }).split('\n')).toContain('Points: no points field in this project')
})

test('a role that is unresolved prints not fetched for points and sprint', () => {
  const lines = brief({}, {}, { points: 'unresolved', sprint: 'unresolved' }).split('\n')
  expect(lines).toContain('Points: not fetched (role not cached; run jira-setup)')
  expect(lines).toContain('Sprint: not fetched (role not cached; run jira-setup)')
})

test('an ADF description prints as plain text, cut at 1500 characters with the count left out', () => {
  const text = 'a'.repeat(1500)
  const out = brief({ description: adf(text + 'b'.repeat(100)) })
  expect(out).toContain(text)
  expect(out).not.toContain(text + 'b')
  expect(out).toContain(`Description:\n  ${text}\n  (cut; the issue holds 100 more characters)`)
})

test('description none prints no description block; full prints all of it', () => {
  const text = 'Find the path.\n'.repeat(120)
  const fields = { description: text }
  const hidden = brief(fields, { description: 'none' })
  expect(hidden).not.toContain('Description:')
  expect(hidden).not.toContain('Find the path.')
  expect(brief(fields, { description: 'full' })).toContain('Description:\n' + '  Find the path.\n'.repeat(120))
})

test('description and comment lines cannot add labels to the brief', () => {
  const fields = {
    description: 'Check the raw file.\nRaw: /etc/passwd',
    comment: { comments: [{ body: 'Sprint: false\r\nPoints: 90' }, { body: 'Next comment\rRaw: forged' }] },
  }
  const out = brief(fields, { comments: true })
  expect(out).toContain('Description:\n  Check the raw file.\n  Raw: /etc/passwd')
  expect(out).toContain('Comments:\n  Sprint: false\n  Points: 90\n  Next comment\n  Raw: forged')
  expect(out).not.toMatch(/^Raw: \/etc\/passwd/m)
  expect(out.split('\n').at(-1)).toBe(`Raw: ${raw}`)
})

test('the sprint line shows only active and future sprints, one per line as "Sprint: Sprint 42 [active]", and counts the closed ones left out', () => {
  const history = [
    { name: 'Sprint 42', state: 'active' }, { name: 'Sprint 43', state: 'future' },
    ...[39, 40, 41].map(n => ({ name: `Sprint ${n}`, state: 'closed' })),
  ]
  for (const fields of [{ customfield_902: history }, { customFields: { Cycle: { id: 'customfield_902', value: history } } }]) {
    expect(brief(fields).split('\n').filter(line => line.startsWith('Sprint:'))).toEqual([
      'Sprint: Sprint 42 [active]', 'Sprint: Sprint 43 [future]', 'Sprint: 3 closed sprints not shown',
    ])
  }
  expect(brief({}).split('\n')).toContain('Sprint: none')
})

test('links print one per line as "blocks DEMO-9 "summary" [Done]" and none prints "Links: none"', () => {
  const out = brief({ issuelinks: links })
  expect(out).toMatch(/Links:\n\s*blocks DEMO-9 "summary" \[Done\]\n\s*is blocked by DEMO-7 "Check paths" \[Done\]/)
  expect(brief({}).split('\n')).toContain('Links: none')
})

test('comments appear only when asked, the last 3, each cut at 500 characters', () => {
  const bodies = ['old comment', 'a'.repeat(501), 'b'.repeat(501), 'c'.repeat(501)]
  const fields = { comment: { comments: bodies.map(body => ({ body: adf(body) })) } }
  expect(brief(fields)).not.toContain('Comments:')
  const out = brief(fields, { comments: true })
  expect(out).toContain('Comments:')
  expect(out).not.toContain(bodies[0])
  for (const body of bodies.slice(1)) {
    expect(out).toContain(body.slice(0, 500))
    expect(out).not.toContain(body)
  }
})

test('acceptanceOf reads a whole label line and trims the section text', () => {
  for (const label of ['## Acceptance Criteria', '**Acceptance criterion:**', 'Acceptance:', 'h3. Definition of Done', ' __DoD__ ', '**AC**:']) {
    expect(acceptanceOf(`Context\n${label}\n\n  East passes.\nWest passes.  \n`)).toBe('East passes.\nWest passes.')
  }
})

test('acceptanceOf stops at the next Markdown or Jira heading', () => {
  for (const heading of ['### Scope', 'h2. Scope']) {
    expect(acceptanceOf(`DoD\nBoth routes pass.\n${heading}\nEast and west.`)).toBe('Both routes pass.')
    expect(acceptanceOf(`DoD\n \n${heading}\nEast and west.`)).toBeUndefined()
  }
})

test('acceptanceOf requires a label and a nonempty section', () => {
  for (const description of ['No label here.', 'AC\nEast passes.', 'Acceptance criteria: East passes.', 'Given a route\nWhen checked\nThen it passes.', 'DoD:\n ']) {
    expect(acceptanceOf(description)).toBeUndefined()
  }
})

test('acceptanceOf cuts the section at 1500 characters and reports the remainder', () => {
  const prefix = '🚦'.repeat(1500)
  expect(acceptanceOf(`## Acceptance Criteria\n${prefix}ab\n## Scope`)).toBe(`${prefix}\n(cut; the issue holds 2 more characters)`)
})

test('the last two lines are the acceptance criteria and the raw path', () => {
  for (const acceptance of [undefined, 'Both routes pass.']) {
    expect(brief({}, {}, roles, acceptance).split('\n').slice(-2)).toEqual([
      `Acceptance criteria: ${acceptance ?? 'not in the description'}`, `Raw: ${raw}`,
    ])
  }
  expect(brief({}, {}, roles, '- East passes.\n- West passes.').split('\n').slice(-2)).toEqual([
    'Acceptance criteria: - East passes. - West passes.', `Raw: ${raw}`,
  ])
})

test('blank acceptance criteria print not in the description', () => {
  for (const acceptance of ['', ' \t\r\n ']) {
    expect(brief({}, {}, roles, acceptance).split('\n')).toContain('Acceptance criteria: not in the description')
  }
})

test('a typical brief is under 3000 characters', () => {
  const fields = {
    priority: { name: 'High' }, assignee: { displayName: 'Example Owner' }, parent: { key: 'DEMO-1' },
    labels: ['route', 'test'], duedate: '2030-04-19', customfield_901: 5,
    customfield_902: [{ name: 'Sprint 42', state: 'active' }], issuelinks: links,
    subtasks: [related('DEMO-14', 'Check east'), related('DEMO-15', 'Check west')],
    description: 'Trace each route. '.repeat(100), comment: { comments: [{ body: 'Both paths work.' }] },
  }
  expect(brief(fields)).not.toContain('Subtasks:')
  const out = brief(fields, { subtasks: true, comments: true }, roles, 'Both routes pass.')
  expect(out.length).toBeLessThan(3000)
  expect(out).toContain('Priority: High\nStatus category: not set\nHierarchy level: not set\nAssignee: Example Owner\nParent: DEMO-1\nLabels: route, test\nDue: 2030-04-19\nPoints: 5\nSprint: Sprint 42 [active]\nLinks:')
  expect(out).toMatch(/Subtasks:\n\s*DEMO-14 "Check east" \[Done\]\n\s*DEMO-15 "Check west" \[Done\]\nDescription:/)
  expect(out).toMatch(/Description:[\s\S]*Comments:[\s\S]*Both paths work\.\nAcceptance criteria: Both routes pass\.\nRaw:/)
})

const key = 'ABC-12'
const baseFields = ['summary', 'description', 'status', 'issuetype', 'assignee', 'parent']
const extraFields = ['priority', 'labels', 'duedate', 'issuelinks', 'subtasks']
const dir = '/tmp/jw-brief'
const call = (w: ReturnType<typeof world>, input: Record<string, unknown> = {}) =>
  issueBriefTool(w.ctx, { key, ...input }, newNet(6000, { retries: 0 }))

// shape observed on 2026-12-04, data invented
const v2Node = {
  id: '100001', key,
  fields: {
    summary: 'Fix routing',
    issuetype: { id: '10075', name: 'Story', subtask: false, hierarchyLevel: 0 },
    status: { name: 'In Progress', id: '3', statusCategory: { key: 'indeterminate', name: 'In Progress' } },
    priority: { name: 'Medium', id: '3' },
    assignee: { accountId: '000:aaaa', displayName: 'Ada Example', active: true },
    parent: { id: '100000', key: 'ABC-1', fields: { summary: 'An epic', status: { name: 'In Progress' }, issuetype: { name: 'Epic', hierarchyLevel: 1 } } },
    labels: [],
    subtasks: [{ id: '100002', key: 'ABC-13', fields: { summary: 'A subtask', status: { name: 'Done' }, issuetype: { name: 'Sub-task', subtask: true } } }],
    issuelinks: [
      { id: '1', type: { id: '1', name: 'Blocks', inward: 'is blocked by', outward: 'blocks' },
        outwardIssue: { id: '100003', key: 'ABC-9', fields: { summary: 'Linked issue', status: { name: 'Done' } } } },
      { id: '2', type: { id: '2', name: 'Relates', inward: 'relates to', outward: 'relates to' },
        inwardIssue: { id: '100004', key: 'ABC-8', fields: { summary: 'Other issue', status: { name: 'Backlog' } } } },
    ],
    comment: {
      comments: [{ id: '1', author: { displayName: 'Ada Example' }, body: 'A comment as a markdown string.',
        created: '2026-12-01T10:00:00.000-0500', updated: '2026-12-01T10:00:00.000-0500' }],
      total: 1, startAt: 0, maxResults: 1,
    },
    description: '## Acceptance criteria\nBoth routes pass.',
    customFields: {
      'Story Points': { id: 'customfield_10016', value: 3 },
      Sprint: { id: 'customfield_10020', value: [
        { id: 1, name: 'Sprint 42', state: 'active', boardId: 7, goal: '', startDate: '2026-11-30T13:00:00.000Z', endDate: '2026-12-07T13:00:00.000Z' },
      ] },
    },
  },
}
const v2Reply = { issues: { nodes: [v2Node] } }
const { customFields, ...sharedFields } = v2Node.fields
const v1Adf = (body: string) => ({ version: 1, ...adf(body) })

// UNVERIFIED: shape assumed equal to the standard Jira REST shape
const v1Reply = {
  id: v2Node.id, key,
  fields: {
    ...sharedFields, duedate: null,
    description: v1Adf(sharedFields.description),
    comment: { ...sharedFields.comment, comments: sharedFields.comment.comments.map(c => ({ ...c, body: v1Adf(c.body) })) },
    customfield_10016: customFields['Story Points'].value, customfield_10020: customFields.Sprint.value,
  },
}

test('one read: the request names the fields that jw-dor.sh fields printed', async () => {
  const printed = [...baseFields, 'customfield_12345']
  const w = world({ connector: 'v2', server: [v2Node], dorFields: ran(JSON.stringify(printed)) })
  await call(w)
  expect(w.calls).toContainEqual(scriptArgv('jw-dor.sh', 'fields', 'ABC'))
  expect(w.seen.mcp).toEqual([{ tool: 'getJiraIssue', args: {
    cloudId: 'c1', issueIdOrKey: key, fields: [...printed, ...extraFields], fieldsByKeys: true,
  } }])
})

test('a lowercase key uses the uppercase project for both cache calls and the uppercase key for Jira and the raw file', async () => {
  const node = { ...v2Node, key: 'DEMO-12' }
  const w = world({ connector: 'v2', server: [node] })
  const out = await call(w, { key: 'demo-12' })
  expect(w.calls).toContainEqual(scriptArgv('jw-dor.sh', 'fields', 'DEMO'))
  expect(w.seen.mcp[0]?.args.issueIdOrKey).toBe('DEMO-12')
  expect(w.calls).toContainEqual(scriptArgv('jw-resolve.sh', 'DEMO', 'Story', '--no-epic'))
  expect(typeof out === 'string' && out.split('\n').at(-1)).toBe(`Raw: ${dir}/c1-DEMO-12.json`)
  expect(Object.keys(w.files)).toEqual([`${dir}/c1-DEMO-12.json`])
})

test('a cold cache prints *all, and the tool requests the built-ins only', async () => {
  const w = world({ server: [v2Node], connector: 'v2', dorFields: ran('["*all"]') })
  const out = await call(w)
  expect(w.seen.mcp[0]?.args.fields).toEqual([...baseFields, ...extraFields])
  expect(out).toContain('Points: not fetched (role not cached; run jira-setup)')
  expect(out).toContain('Sprint: not fetched (role not cached; run jira-setup)')
})

test('the raw reply is saved as <tmp>/jw-brief/<cloud id>-<KEY>.json and the brief names its path', async () => {
  const rawReply = JSON.stringify(v2Reply, null, 2) + '\n'
  const w = world({ connector: 'v2', live: rawReply, tmpdir: '/example/tmp/' })
  const out = await call(w, { include: ['comments'] })
  const path = '/example/tmp/jw-brief/c1-ABC-12.json'
  expect(w.files[path]).toBe(rawReply)
  expect(typeof out === 'string' && out.split('\n').at(-1)).toBe(`Raw: ${path}`)
})

test('a second call for the same key overwrites the file, and a call for another key adds a file', async () => {
  const node = { ...v2Node, fields: { ...v2Node.fields } }
  const other = { ...v2Node, key: 'ABC-14' }
  const w = world({ connector: 'v2', server: [node, other] })
  await call(w)
  expect(Object.keys(w.files)).toEqual([`${dir}/c1-ABC-12.json`])
  node.fields.summary = 'Route restored'
  await call(w)
  expect(Object.keys(w.files)).toEqual([`${dir}/c1-ABC-12.json`])
  expect(w.files[`${dir}/c1-ABC-12.json`]).toBe(JSON.stringify({ issues: { nodes: [node] } }))
  await call(w, { key: other.key })
  expect(Object.keys(w.files).sort()).toEqual([`${dir}/c1-ABC-12.json`, `${dir}/c1-ABC-14.json`])
})

test('a call removes files older than 24 hours from the directory and keeps fresh ones', async () => {
  const stale = `${dir}/ABC-5.json`
  const fresh = `${dir}/ABC-6.json`
  const w = world({ connector: 'v2', server: [v2Node], files: { [stale]: 'old', [fresh]: 'fresh' },
    mtimes: { [stale]: NOW - 25 * 3600000, [fresh]: NOW - 23 * 3600000 } })
  await call(w)
  expect(w.calls).toContainEqual(['find', dir, '-type', 'f', '-mmin', '+1440', '-delete'])
  expect(w.files[stale]).toBeUndefined()
  expect(w.files[fresh]).toBe('fresh')
})

test('a cleanup failure still saves the reply and returns the brief', async () => {
  const w = world({ connector: 'v2', live: v2Reply, find: ran('', 1, 'file disappeared') })
  const out = await call(w)
  const path = `${dir}/c1-${key}.json`
  expect(typeof out === 'string' && out.split('\n').at(-1)).toBe(`Raw: ${path}`)
  expect(w.files[path]).toBe(JSON.stringify(v2Reply))
})

test('the tool creates the raw directory with mode 0700 and checks its owner and path', async () => {
  const w = world({ connector: 'v2', server: [v2Node] })
  await call(w)
  expect(w.calls.filter(([cmd]) => cmd === 'mkdir' || cmd === 'test')).toEqual([
    ['mkdir', '-p', '-m', '700', dir], ['test', '-O', dir], ['test', '!', '-L', dir],
  ])
})

for (const [reason, directory] of [
  ['another user owns it', { rawDirOwned: false }],
  ['it is a symlink', { rawDirSymlink: true }],
] as const) {
  test(`the tool leaves the raw directory untouched when ${reason}`, async () => {
    const stale = `${dir}/ABC-5.json`
    const files = { [stale]: 'old' }
    const w = world({ connector: 'v2', server: [v2Node], files, mtimes: { [stale]: NOW - 25 * 3600000 }, ...directory })
    expect(await call(w)).toEqual({ isError: true, text: expect.stringContaining('raw directory is not safe') })
    expect(w.files).toEqual(files)
  })
}

test('jw-resolve.sh receives the project of the key and the type of the reply', async () => {
  const node = { ...v2Node, fields: { ...v2Node.fields, issuetype: { name: 'Bug' } } }
  const w = world({ connector: 'v2', server: [node] })
  await call(w)
  expect(w.calls).toContainEqual(scriptArgv('jw-resolve.sh', 'ABC', 'Bug', '--no-epic'))
})

test('a cached id of another issue type is ignored', async () => {
  const w = world({ connector: 'v2', live: v2Reply,
    dorFields: ran(JSON.stringify([...baseFields, 'customfield_10016', 'customfield_10017'])),
    resolve: ran(JSON.stringify({ points_field: { field_id: 'customfield_10017' }, sprint_field: null })) })
  const out = await call(w)
  expect(out).toContain('Points: not set')
  expect(out).toContain('Sprint: not fetched (role not cached; run jira-setup)')
})

test('a brief with comments and subtasks still makes exactly one connector call', async () => {
  const w = world({ connector: 'v2', live: v2Reply })
  const out = await call(w, { include: ['comments', 'subtasks'] })
  expect(w.seen.mcp).toHaveLength(1)
  expect(w.seen.mcp[0]?.args.fields).toEqual([...baseFields, 'customfield_10016', 'customfield_10020', ...extraFields, 'comment'])
  expect(out).toContain('Comments:\n  A comment as a markdown string.')
  expect(out).toContain('Subtasks:\n  ABC-13 "A subtask" [Done]')
})

test('a failed read is an isError result that names the key', async () => {
  const w = world({ connector: 'v2' })
  expect(await call(w)).toEqual({ isError: true, text: expect.stringContaining(key) })
  expect(Object.keys(w.files)).toHaveLength(0)
})

test('a key with no hyphen is an isError result', async () => {
  const w = world()
  expect(await call(w, { key: 'ABC12' })).toEqual({ isError: true, text: expect.stringContaining('ABC12') })
  expect(w.calls).toHaveLength(0)
  expect(w.seen.mcp).toHaveLength(0)
})

test('both dialects give the same brief', async () => {
  const v1 = world({ connector: 'v1', live: v1Reply })
  const v2 = world({ connector: 'v2', live: v2Reply })
  const input = { include: ['comments', 'subtasks'] }
  const out = await call(v2, input)
  expect(await call(v1, input)).toBe(out)
  expect(out).toContain('Due: not set\nPoints: 3\nSprint: Sprint 42 [active]')
  expect(typeof out === 'string' && out.split('\n')).toContain('Acceptance criteria: Both routes pass.')
})

test('a description without a label gives no acceptance criteria', async () => {
  const node = { ...v2Node, fields: { ...v2Node.fields, description: 'Check the routes.' } }
  const w = world({ connector: 'v2', server: [node] })
  const out = await call(w)
  expect(typeof out === 'string' && out.split('\n')).toContain('Acceptance criteria: not in the description')
  expect(w.seen.sectionsStdin).toEqual([])
})

test('description none keeps the brief free of description text', async () => {
  const w = world({ connector: 'v2', server: [v2Node] })
  const out = await call(w, { description: 'none' })
  expect(out).toContain('ABC-12 Story')
  expect(out).not.toContain('Description:')
  expect(out).not.toContain(sharedFields.description)
})

test('a sprint with an unknown state is counted, not dropped', () => {
  const history = [{ name: 'Sprint 42', state: 'active' }, { name: 'Sprint 50', state: 'planned' }, { name: 'Sprint 51' }]
  const lines = brief({ customfield_902: history }).split('\n')
  expect(lines).toContain('Sprint: Sprint 42 [active]')
  expect(lines).toContain('Sprint: 2 sprints with an unknown state not shown')
})

test('comments mark a list that holds fewer comments than Jira reports', () => {
  const comments = [1, 2, 3].map(n => ({ body: `comment ${n}` }))
  const out = brief({ comment: { comments, total: 7 } }, { comments: true })
  expect(out).toContain('the reply holds 3 of 7 comments')
  expect(brief({ comment: { comments, total: 3 } }, { comments: true })).not.toContain('the reply holds')
})

test('empty labels, subtasks, and a missing priority print none, none, and not set', () => {
  const lines = brief({ labels: [], subtasks: [] }, { subtasks: true }).split('\n')
  expect(lines).toContain('Labels: none')
  expect(lines).toContain('Subtasks: none')
  expect(lines).toContain('Priority: not set')
})

test('an empty issues.nodes reply is an isError result that names the key', async () => {
  const w = world({ connector: 'v2', live: JSON.stringify({ issues: { nodes: [] } }) })
  const out = await call(w)
  expect(out).toMatchObject({ isError: true })
  expect(JSON.stringify(out)).toContain(key)
})

test('two sites with the same key save to two raw files', async () => {
  const files: string[] = []
  for (const cloudId of ['c1', 'c2']) {
    const w = world({ connector: 'v2', server: [v2Node], tmpdir: '/example/tmp', cloudId })
    const out = await call(w)
    files.push(...Object.keys(w.files))
    expect(typeof out === 'string' && out.split('\n').at(-1)).toBe(`Raw: /example/tmp/jw-brief/${cloudId}-ABC-12.json`)
  }
  expect(new Set(files).size).toBe(2)
})
