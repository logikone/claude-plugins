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

/** Fetch the issue types of a project from Jira. A short or empty reply is an error, never a smaller list. */
export async function discoverIssueTypes($: Ctx, cloudId: string, project: string, net: Net): Promise<IssueType[]> {
  const reply = await jira(
    $,
    'getJiraProjectIssueTypesMetadata',
    { cloudId, projectIdOrKey: project, maxResults: 200 },
    net,
  )
  const raw = typeEntries(reply.json, project)
  return raw.map(entry => {
    if (typeof entry.name !== 'string' || entry.name === '') {
      throw new ConnectorError('tool_error', `an issue type of ${project} has no name`)
    }
    return {
      id: String(entry.id ?? ''),
      name: entry.name,
      subtask: entry.subtask === true,
      hierarchyLevel: typeof entry.hierarchyLevel === 'number' ? entry.hierarchyLevel : 0,
    }
  })
}

/** The issue types of a project: the cache first, then Jira. A fetch is cached. */
export async function issueTypes(
  $: Ctx,
  input: { project: string; cloud_id?: string; refresh?: boolean },
  net: Net,
): Promise<{ types: IssueType[]; source: 'cache' | 'jira' }> {
  if (input.refresh !== true) {
    const cached = await issueTypesGet($, input.project)
    if (cached !== undefined) return { types: cached, source: 'cache' }
  }
  const cloudId = await resolveCloudId($, input.cloud_id, net)
  const types = await discoverIssueTypes($, cloudId, input.project, net)
  await issueTypesPut($, input.project, types)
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
    },
    net,
  )
  const lines = got.types.map(t => `- ${t.name} (${t.subtask ? 'sub-task' : `hierarchy level ${t.hierarchyLevel}`})`)
  return [`Issue types of ${project} (source: ${got.source}):`, ...lines].join('\n')
}
