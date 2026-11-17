import type { ToolSpec } from 'claude-code'
import { issueTypesGet, issueTypesPut, resolveCloudId } from './cache'
import type { IssueType } from './cache'
import { ConnectorError, jira } from './jira'
import type { Net } from './jira'
import type { Ctx } from './script'

export const ISSUE_TYPES_SPEC: ToolSpec = {
  name: 'issue_types',
  description:
    'List the issue types that one Jira project has, such as Epic, Story, or a custom type. ' +
    'Call it before you create an issue, so that the type name is one the project has: sites name their own types, ' +
    'and a project can lack Story, Task, or Bug. The list comes from the local cache, or from Jira on a miss. ' +
    'Pass refresh true after a create was rejected for its issue type.',
  inputSchema: {
    type: 'object',
    properties: {
      project: { type: 'string', description: 'The project key, such as DEMO.' },
      cloud_id: { type: 'string', description: 'The Atlassian cloud ID or site URL. Omit it to use the cached one.' },
      refresh: { type: 'boolean', description: 'Fetch from Jira even when the cache has the project.' },
    },
    required: ['project'],
  },
  isDeferred: false,
}

type RawType = { id?: unknown; name?: unknown; subtask?: unknown; hierarchyLevel?: unknown }

/**
 * The entries of an issue-type reply: an array, or the `issueTypes` object of the metadata
 * call, as `jw-review.sh` reads it. An empty list, or a list shorter than the reply's own
 * `total`, throws. It never becomes a smaller list, so a review never reads it as "nothing
 * to review".
 */
export function typeEntries(json: unknown, project: string): RawType[] {
  const body = (typeof json === 'object' && json !== null ? json : {}) as { issueTypes?: unknown; total?: unknown }
  const raw = Array.isArray(json) ? json : body.issueTypes
  if (!Array.isArray(raw) || raw.length === 0) {
    throw new ConnectorError('tool_error', `getJiraProjectIssueTypesMetadata returned no issueTypes for ${project}`)
  }
  if (typeof body.total === 'number' && body.total > raw.length) {
    throw new ConnectorError(
      'tool_error',
      `getJiraProjectIssueTypesMetadata returned ${raw.length} of ${body.total} issue types for ${project}`,
    )
  }
  return raw as RawType[]
}

/** The level of an issue type: that of its first issue, or `null` when the project holds no issue of the type. */
async function probeLevel($: Ctx, cloudId: string, project: string, type: string, net: Net): Promise<number | null> {
  const quoted = type.replace(/["\\]/g, '\\$&')
  const reply = await jira(
    $,
    'searchJiraIssuesUsingJql',
    { cloudId, jql: `project = "${project}" AND issuetype = "${quoted}" ORDER BY key ASC`, fields: ['issuetype'], maxResults: 1 },
    net,
  )
  const nodes = (reply.json as { issues?: { nodes?: unknown } } | undefined)?.issues?.nodes
  const first = Array.isArray(nodes) ? (nodes[0] as { fields?: { issuetype?: { hierarchyLevel?: unknown } } } | undefined) : undefined
  const level = first?.fields?.issuetype?.hierarchyLevel
  return typeof level === 'number' ? level : null
}

/**
 * Fetch the issue types of a project from Jira. A short or empty reply is an error, never a smaller
 * list. The V1 connector lists a level for each type. The V2 connector lists none, and a sub-task
 * is always -1. With `levels`, each other type without a level is probed for one. A probe that
 * fails throws, so a list never carries a guess.
 */
export async function discoverIssueTypes(
  $: Ctx,
  cloudId: string,
  project: string,
  net: Net,
  opts: { levels?: boolean } = {},
): Promise<IssueType[]> {
  const reply = await jira(
    $,
    'getJiraProjectIssueTypesMetadata',
    { cloudId, projectIdOrKey: project, maxResults: 200 },
    net,
  )
  const raw = typeEntries(reply.json, project)
  const types: IssueType[] = []
  for (const entry of raw) {
    if (typeof entry.name !== 'string' || entry.name === '') {
      throw new ConnectorError('tool_error', `an issue type of ${project} has no name`)
    }
    const subtask = entry.subtask === true
    let level: number | null | undefined = typeof entry.hierarchyLevel === 'number' ? entry.hierarchyLevel : subtask ? -1 : undefined
    if (level === undefined && opts.levels === true) level = await probeLevel($, cloudId, project, entry.name, net)
    types.push({ id: String(entry.id ?? ''), name: entry.name, subtask, ...(level === undefined ? {} : { hierarchyLevel: level }) })
  }
  return types
}

/** The level of each type whose level is known, by name. A type with a null level, or none, is left out. */
export const levelsOf = (types: readonly IssueType[]): Map<string, number> =>
  new Map(types.flatMap(t => (typeof t.hierarchyLevel === 'number' ? [[t.name, t.hierarchyLevel] as [string, number]] : [])))

/** Whether a list says what each of its types sits at. A type whose level is `null` has been probed. */
const hasLevels = (types: readonly IssueType[]): boolean => types.every(t => t.hierarchyLevel !== undefined)

/**
 * The issue types of a project: the cache first, then Jira. A fetch is cached. With `levels`, a
 * cached list that lacks a level counts as a miss, because only a fetch with `levels` reads one.
 */
export async function issueTypes(
  $: Ctx,
  input: { project: string; cloud_id?: string; refresh?: boolean; levels?: boolean },
  net: Net,
): Promise<{ types: IssueType[]; source: 'cache' | 'jira' }> {
  const cloudId = await resolveCloudId($, input.cloud_id, net)
  if (input.refresh !== true) {
    const cached = await issueTypesGet($, input.project, cloudId)
    if (cached !== undefined && (input.levels !== true || hasLevels(cached))) return { types: cached, source: 'cache' }
  }
  const types = await discoverIssueTypes($, cloudId, input.project, net, { levels: input.levels === true })
  await issueTypesPut($, input.project, types, cloudId)
  return { types, source: 'jira' }
}

/** The text that the `issue_types` tool returns to the model. */
export async function issueTypesTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string> {
  const project = input.project
  if (typeof project !== 'string' || project === '') {
    throw new Error('issue_types needs a project key, such as "DEMO"')
  }
  const got = await issueTypes(
    $,
    {
      project,
      cloud_id: typeof input.cloud_id === 'string' ? input.cloud_id : undefined,
      refresh: input.refresh === true,
      levels: true,
    },
    net,
  )
  const levelText = (t: IssueType): string =>
    t.subtask
      ? 'sub-task'
      : typeof t.hierarchyLevel === 'number'
        ? `hierarchy level ${t.hierarchyLevel}`
        : 'hierarchy level unknown: the project has no issue of this type'
  const lines = got.types.map(t => `- ${t.name} (${levelText(t)})`)
  return [`Issue types of ${project} (source: ${got.source}):`, ...lines].join('\n')
}
