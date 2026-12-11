import type { ToolSpec } from 'claude-code'
import { resolveCloudId } from './cache'
import { ConnectorError, jira } from './jira'
import type { Net } from './jira'
import { runScript } from './script'
import type { Ctx, Run } from './script'
import type { Answer } from './tools'
import { plain } from './text'

export type Roles = {
  points: { id: string; name?: string } | null | 'unresolved'
  sprint: { id: string } | null | 'unresolved'
}

export type BriefOptions = { description: 'cut' | 'full' | 'none'; comments: boolean; subtasks: boolean }

const NOT_FETCHED = 'not fetched (role not cached; run jira-setup)'
const DESCRIPTION_LIMIT = 1500
const COMMENT_LIMIT = 500
const LINE_BREAK = /\r\n|[\r\n\u2028\u2029]/g

const object = (value: unknown): Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value) ? value as Record<string, unknown> : {}

const list = (value: unknown): unknown[] => Array.isArray(value) ? value : []
const text = (value: unknown, fallback = 'not set'): string => typeof value === 'string' && value !== '' ? value : fallback

function customValue(fields: Record<string, unknown>, role: { id: string } | null): unknown {
  if (role === null) return undefined
  if (Object.hasOwn(fields, role.id)) return fields[role.id]
  for (const entry of Object.values(object(fields.customFields))) {
    const field = object(entry)
    if (field.id === role.id) return field.value
  }
  return undefined
}

function pointsText(fields: Record<string, unknown>, role: Roles['points']): string {
  if (role === 'unresolved') return NOT_FETCHED
  if (role === null) return 'no points field in this project'
  const value = customValue(fields, role)
  if (typeof value === 'number') return String(value)
  return text(typeof value === 'string' ? value : object(value).value)
}

function sprintLines(fields: Record<string, unknown>, role: Roles['sprint']): string[] {
  if (role === 'unresolved') return [`Sprint: ${NOT_FETCHED}`]
  const lines: string[] = []
  let closed = 0
  let unknown = 0
  for (const entry of list(customValue(fields, role))) {
    const { name, state } = object(entry)
    if (state === 'closed') closed++
    else if (state === 'active' || state === 'future') lines.push(`Sprint: ${text(name)} [${state}]`)
    else unknown++
  }
  if (closed > 0) lines.push(`Sprint: ${closed} closed sprint${closed === 1 ? '' : 's'} not shown`)
  if (unknown > 0) lines.push(`Sprint: ${unknown} sprint${unknown === 1 ? '' : 's'} with an unknown state not shown`)
  return lines.length ? lines : ['Sprint: none']
}

function issueLine(issue: Record<string, unknown>): string {
  const fields = object(issue.fields)
  return `${text(issue.key)} "${text(fields.summary)}" [${text(object(fields.status).name)}]`
}

function linkLines(links: unknown): string[] {
  const lines: string[] = []
  for (const entry of list(links)) {
    const link = object(entry)
    const type = object(link.type)
    const target = object(link.outwardIssue ?? link.inwardIssue)
    if (typeof target.key !== 'string') continue
    const relation = link.outwardIssue == null ? type.inward : type.outward
    lines.push(`${text(relation)} ${issueLine(target)}`)
  }
  return lines
}

function block(label: string, items: string[]): string[] {
  return items.length ? [`${label}:`, ...items.map(item => `  ${item.replace(LINE_BREAK, '\n  ')}`)] : [`${label}: none`]
}

function bodyText(body: unknown): string {
  const result = plain(body)
  // An ADF block adds a final newline after its text.
  return typeof body === 'string' ? result : result.replace(/\n$/, '')
}

function cut(body: string, limit: number, count: boolean): string {
  if (body.length <= limit) return body
  const characters = Array.from(body)
  if (characters.length <= limit) return body
  const prefix = characters.slice(0, limit).join('')
  return count ? `${prefix}\n(cut; the issue holds ${characters.length - limit} more characters)` : prefix
}

function isAcceptanceLabel(line: string): boolean {
  const unwrap = (value: string) => value.trim().replace(/^[*_]+|[*_]+$/g, '').trim()
  const label = unwrap(line.trim().toLowerCase().replace(/^h[1-6]\.\s*/, '').replace(/^#+\s*/, ''))
  const core = unwrap(label.replace(/:$/, ''))
  return /^(acceptance( criteri(a|on))?|definition of done|dod)$/.test(core) || (core === 'ac' && label.endsWith(':'))
}

/** Return the text after the first acceptance label up to the next heading. */
export function acceptanceOf(description: string): string | undefined {
  const lines = description.split(LINE_BREAK)
  const label = lines.findIndex(isAcceptanceLabel)
  if (label === -1) return undefined
  let end = label + 1
  while (end < lines.length && !/^(?:#{1,6}|h[1-6]\.)\s/.test(lines[end]!)) end++
  const section = lines.slice(label + 1, end).join('\n').trim()
  return section ? cut(section, DESCRIPTION_LIMIT, true) : undefined
}

export function formatBrief(
  node: { key: string; fields: Record<string, unknown> },
  roles: Roles,
  sections: { acceptance: string | undefined },
  rawPath: string,
  options: BriefOptions,
): string {
  const fields = node.fields
  const status = object(fields.status)
  const issueType = object(fields.issuetype)
  const lines = [
    `${node.key} ${text(issueType.name)} "${text(fields.summary)}" [${text(status.name)}]`,
    `Priority: ${text(object(fields.priority).name)}`,
    `Status category: ${text(object(status.statusCategory).key)}`,
    `Hierarchy level: ${typeof issueType.hierarchyLevel === 'number' ? issueType.hierarchyLevel : 'not set'}`,
    `Assignee: ${text(object(fields.assignee).displayName, 'unassigned')}`,
    `Parent: ${text(object(fields.parent).key, 'none')}`,
    `Labels: ${list(fields.labels).filter(label => typeof label === 'string').join(', ') || 'none'}`,
    `Due: ${text(fields.duedate)}`,
    `Points: ${pointsText(fields, roles.points)}`,
    ...sprintLines(fields, roles.sprint),
    ...block('Links', linkLines(fields.issuelinks)),
  ]
  if (options.subtasks) lines.push(...block('Subtasks', list(fields.subtasks).map(issue => issueLine(object(issue)))))
  if (options.description !== 'none') {
    const body = bodyText(fields.description) || 'not set'
    lines.push(...block('Description', [options.description === 'cut' ? cut(body, DESCRIPTION_LIMIT, true) : body]))
  }
  if (options.comments) {
    const thread = object(fields.comment)
    const all = list(thread.comments)
    const shown = all.slice(-3).map(comment => cut(bodyText(object(comment).body), COMMENT_LIMIT, false))
    if (typeof thread.total === 'number' && thread.total > all.length) {
      shown.push(`(the reply holds ${all.length} of ${thread.total} comments; the last ones shown may not be the latest)`)
    }
    lines.push(...block('Comments', shown))
  }
  const acceptance = sections.acceptance?.trim() ? sections.acceptance.replace(LINE_BREAK, ' ') : 'not in the description'
  lines.push(`Acceptance criteria: ${acceptance}`, `Raw: ${rawPath}`)
  return lines.join('\n')
}

export const BRIEF_SPEC: ToolSpec = {
  name: 'issue_brief',
  description: 'Read one Jira issue and return a brief. The last line gives the path to the raw reply.',
  inputSchema: {
    type: 'object',
    properties: {
      key: { type: 'string', description: 'The issue key, such as ABC-12.' },
      include: { type: 'array', items: { type: 'string', enum: ['comments', 'subtasks'] },
        description: 'Include the last three comments or the subtasks.' },
      description: { type: 'string', enum: ['cut', 'full', 'none'], default: 'cut',
        description: 'Show the first 1,500 characters, show the full description, or omit it.' },
    },
    required: ['key'],
  },
  isDeferred: false,
}

function checkedOutput(command: string, run: Run): string {
  if (run.exitCode !== 0) throw new Error(`${command} failed (exit ${run.exitCode}): ${run.stderr.trim()}`)
  return run.stdout
}

async function briefFields($: Ctx, project: string, comments: boolean): Promise<string[]> {
  const run = await runScript($, 'jw-dor.sh', ['fields', project])
  const printed: unknown = JSON.parse(checkedOutput('jw-dor.sh fields', run))
  if (!Array.isArray(printed) || !printed.every(field => typeof field === 'string')) {
    throw new Error('jw-dor.sh fields must return a list of field names')
  }
  const fields = printed.includes('*all') ? ['summary', 'description', 'status', 'issuetype', 'assignee', 'parent'] : printed
  return [...new Set([...fields, 'priority', 'labels', 'duedate', 'issuelinks', 'subtasks', ...(comments ? ['comment'] : [])])]
}

function fetchedRole(entry: unknown, fields: string[]): Roles['points'] {
  const { field_id: id, field_name: name } = object(entry)
  if (id === null) return null
  if (typeof id !== 'string' || !fields.includes(id)) return 'unresolved'
  return typeof name === 'string' ? { id, name } : { id }
}

async function saveReply($: Ctx, cloudId: string, key: string, reply: string): Promise<string> {
  const tmp = (await $.env.get('TMPDIR')) || '/tmp'
  const dir = `${tmp.replace(/\/+$/, '')}/jw-brief`
  checkedOutput('mkdir', await $.process.run(['mkdir', '-p', '-m', '700', dir]))
  if ((await $.process.run(['test', '-O', dir])).exitCode !== 0 ||
      (await $.process.run(['test', '!', '-L', dir])).exitCode !== 0) {
    throw new Error(`raw directory is not safe: ${dir}`)
  }
  await $.process.run(['find', dir, '-type', 'f', '-mmin', '+1440', '-delete'])
  const site = cloudId.replace(/[^A-Za-z0-9_-]/g, '_')
  const path = `${dir}/${site}-${key}.json`
  await $.fs.write(path, reply)
  return path
}

export async function issueBriefTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<Answer> {
  const inputKey = typeof input.key === 'string' ? input.key : ''
  if (!/^[A-Za-z][A-Za-z0-9_]*-[0-9]+$/.test(inputKey)) {
    return { text: `issue_brief needs an issue key, such as ABC-12. Received "${inputKey}".`, isError: true }
  }
  const key = inputKey.toUpperCase()

  try {
    const project = key.slice(0, key.indexOf('-'))
    const include = list(input.include)
    const options: BriefOptions = {
      description: input.description === 'full' || input.description === 'none' ? input.description : 'cut',
      comments: include.includes('comments'),
      subtasks: include.includes('subtasks'),
    }
    const cloudId = await resolveCloudId($, undefined, net)
    const fields = await briefFields($, project, options.comments)
    const reply = await jira($, 'getJiraIssue', { cloudId, issueIdOrKey: key, fields }, net)
    const body = object(reply.json)
    const nodes = object(body.issues).nodes
    const node = Array.isArray(nodes) ? object(nodes[0]) : body
    const issueFields = object(node.fields)
    const type = object(issueFields.issuetype).name
    if (typeof node.key !== 'string' || typeof type !== 'string' || type === '') {
      throw new ConnectorError('tool_error', 'getJiraIssue returned no issue with an issue type')
    }
    const resolved = await runScript($, 'jw-resolve.sh', [project, type, '--no-epic'])
    const cached = object(JSON.parse(checkedOutput('jw-resolve.sh', resolved)))
    const roles = { points: fetchedRole(cached.points_field, fields), sprint: fetchedRole(cached.sprint_field, fields) }
    const acceptance = acceptanceOf(plain(issueFields.description))
    const rawPath = await saveReply($, cloudId, key, reply.text)
    return formatBrief({ key: node.key, fields: issueFields }, roles, { acceptance }, rawPath, options)
  } catch (error) {
    const reason = error instanceof ConnectorError ? `${error.reason}: ${error.message}` : String(error)
    return { text: `issue_brief ${key}: ${reason}`, isError: true }
  }
}
