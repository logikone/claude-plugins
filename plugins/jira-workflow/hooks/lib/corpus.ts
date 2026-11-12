import { resolveCloudId } from './cache'
import type { Doc } from './bm25'
import { issueTypes } from './issue-types'
import { ConnectorError, jira } from './jira'
import type { Net } from './jira'
import { readMirror, toRecord } from './mirror'
import type { MirrorRecord } from './mirror'
import { runScript } from './script'
import type { Ctx } from './script'
import { FIELDS, syncProject, SyncError } from './sync'
import { ageText, daysAgo, epoch } from './time'

// The mirrors that a ranking tool reads. A tool loads every project of `jira_projects`, syncs
// a mirror that is old or missing, and builds the header that every answer starts with. The
// header shows when each mirror last synced, because a stale mirror must never look fresh.

export type MirrorSettings = {
  max_age_hours: number
  similar_threshold: number
  superseded_after_days: number
  superseded_threshold: number
}

export type Corpus = {
  /** The projects of the repo, in the order of `jira_projects`. */
  projects: string[]
  records: MirrorRecord[]
  header: string[]
  settings: MirrorSettings
  now: number
  unavailable: { project: string; reason: string }[]
}

export const CAVEAT = 'Ranking is text similarity, not judgment.'

const HOUR_MS = 3_600_000
const SETTING_KEYS = ['max_age_hours', 'similar_threshold', 'superseded_after_days', 'superseded_threshold'] as const

async function settingsOf($: Ctx): Promise<MirrorSettings> {
  const run = await runScript($, 'jw-config.sh', ['mirror'])
  if (run.exitCode !== 0) throw new Error(`jw-config.sh mirror failed (exit ${run.exitCode}): ${run.stderr.trim()}`)
  const parsed = JSON.parse(run.stdout) as Record<string, unknown>
  for (const key of SETTING_KEYS) {
    if (typeof parsed[key] !== 'number') throw new Error(`jw-config.sh mirror printed no number for ${key}`)
  }
  return parsed as unknown as MirrorSettings
}

async function projectsOf($: Ctx): Promise<string[]> {
  const run = await runScript($, 'jw-config.sh', ['get', 'jira_projects'])
  const projects = run.stdout.split('\n').filter(p => p.trim() !== '')
  if (run.exitCode !== 0 || projects.length === 0) {
    throw new Error(`jw-config.sh get jira_projects failed (exit ${run.exitCode}): ${run.stderr.trim()}`)
  }
  // The value goes into JQL and into a directory name, so it must have the shape of a project key.
  const bad = projects.find(p => !/^[A-Za-z][A-Za-z0-9_]*$/.test(p))
  if (bad !== undefined) throw new Error(`jira_projects holds "${bad}" which is not a project key`)
  return projects
}

function why(error: unknown): string {
  if (error instanceof ConnectorError || error instanceof SyncError) return `${error.reason}: ${error.message}`
  return error instanceof Error ? error.message : String(error)
}

const thousands = (n: number): string => String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ',')

type Loaded = { lines: string[]; records: MirrorRecord[]; unavailable?: { project: string; reason: string } }

/** One project: read its mirror, sync it when it is missing, forced, or old, and say how it stands. */
async function loadProject(
  $: Ctx,
  cloudId: string,
  project: string,
  settings: MirrorSettings,
  now: number,
  refresh: boolean,
  net: Net,
): Promise<Loaded> {
  let mirror: Awaited<ReturnType<typeof readMirror>>
  try {
    mirror = await readMirror($, cloudId, project)
  } catch {
    mirror = undefined // A mirror that cannot be read is synced in full.
  }
  const syncedAt = mirror === undefined ? undefined : epoch(mirror.meta.syncedAt)
  const old = syncedAt === undefined || now - syncedAt > settings.max_age_hours * HOUR_MS

  let reason: string | undefined
  if (mirror === undefined || refresh || old) {
    $.ui.toast(`jira-workflow: syncing the ${project} mirror`)
    try {
      await syncProject($, cloudId, project, net)
      const fresh = await readMirror($, cloudId, project)
      if (fresh === undefined) throw new Error(`the mirror of ${project} cannot be read after its sync`)
      mirror = fresh
    } catch (error) {
      reason = why(error)
    }
  }

  if (mirror === undefined) {
    return { lines: [`Mirror ${project}: unavailable: ${reason}`], records: [], unavailable: { project, reason: reason ?? 'unknown' } }
  }
  const at = epoch(mirror.meta.syncedAt)
  const age = ageText(at === undefined ? 0 : now - at)
  if (reason !== undefined) {
    const cut = reason.replace(/\.$/, '')
    return { lines: [`Mirror ${project} is stale: ${cut}. Showing the sync of ${mirror.meta.syncedAt}, ${age} ago.`], records: mirror.records }
  }
  const count = mirror.records.length
  return {
    lines: [`Mirror ${project}: ${thousands(count)} issue${count === 1 ? '' : 's'}, synced ${mirror.meta.syncedAt}, ${age} ago.`],
    records: mirror.records,
  }
}

/**
 * The records of every mirrored project, and the header of an answer. A project with no
 * mirror and a failed sync is unavailable: its header line says why, the header names
 * what the answer leaves out, and the other projects still answer. With no mirror at all,
 * the load throws and names every reason.
 */
export async function loadCorpus($: Ctx, input: { refresh?: boolean }, net: Net): Promise<Corpus> {
  const cloudId = await resolveCloudId($, undefined, net)
  const projects = await projectsOf($)
  const settings = await settingsOf($)
  const now = await $.clock.now()

  const records: MirrorRecord[] = []
  const header: string[] = []
  const unavailable: { project: string; reason: string }[] = []
  for (const project of projects) {
    const loaded = await loadProject($, cloudId, project, settings, now, input.refresh === true, net)
    header.push(...loaded.lines)
    records.push(...loaded.records)
    if (loaded.unavailable !== undefined) unavailable.push(loaded.unavailable)
  }
  if (unavailable.length === projects.length) {
    throw new Error(`no mirror is available. ${unavailable.map(u => `${u.project}: ${u.reason}`).join('; ')}`)
  }
  if (unavailable.length > 0) header.push(`This answer leaves out ${unavailable.map(u => u.project).join(', ')}.`)
  header.push(CAVEAT)
  return { projects, records, header, settings, now, unavailable }
}

/**
 * A tool call that names a project must name one that it can read. A project that the repo does
 * not list, or one whose mirror is unavailable, throws: an answer built on it would read as
 * "nothing found" when the tool never looked.
 */
export function requireProject(corpus: Corpus, project: string): void {
  const missing = corpus.unavailable.find(u => u.project === project)
  if (missing !== undefined) throw new Error(`the mirror of ${project} is unavailable: ${missing.reason}`)
  if (!corpus.projects.includes(project)) throw new Error(`${project} is not in jira_projects of this repo`)
}

/**
 * One issue read live by key, as a record with its whole description. A reply that is not an
 * issue is an error.
 */
export async function liveIssue($: Ctx, key: string, net: Net): Promise<MirrorRecord> {
  const cut = key.lastIndexOf('-')
  if (cut < 1) throw new Error(`"${key}" is not an issue key`)
  const project = key.slice(0, cut)
  const cloudId = await resolveCloudId($, undefined, net)
  const types = await issueTypes($, { project, cloud_id: cloudId }, net)
  const reply = await jira($, 'getJiraIssue', { cloudId, issueIdOrKey: key, fields: FIELDS }, net)
  // A live reply holds the issue under issues.nodes, as a search does.
  const nodes = (reply.json as { issues?: { nodes?: unknown } } | undefined)?.issues?.nodes
  const node = Array.isArray(nodes) ? (nodes[0] as { key?: unknown; fields?: unknown } | undefined) : undefined
  if (typeof node?.key !== 'string' || typeof node.fields !== 'object' || node.fields === null) {
    throw new ConnectorError('tool_error', `getJiraIssue returned no issue for ${key}`)
  }
  return toRecord(node, project, new Map(types.types.map(t => [t.name, t.hierarchyLevel])), Infinity)
}

/** One document per record. A container's text also holds the summaries of its children. */
export function docsOf(records: readonly MirrorRecord[]): Doc[] {
  const children = new Map<string, string[]>()
  for (const record of records) {
    if (record.parent === null) continue
    const list = children.get(record.parent)
    if (list === undefined) children.set(record.parent, [record.summary])
    else list.push(record.summary)
  }
  return records.map(record => ({
    id: record.key,
    summary: record.summary,
    body: record.level >= 1 ? [record.description, ...(children.get(record.key) ?? [])].join('\n') : record.description,
  }))
}

/**
 * The part of a hit line between the brackets: type, status, and ages. A done issue shows
 * when it closed in place of when it changed.
 */
export function describe(record: MirrorRecord, now: number): string {
  const created = daysAgo(now, record.created)
  const closed = record.category === 'done' ? daysAgo(now, record.resolved) : undefined
  const updated = daysAgo(now, record.updated)
  const parts = [record.type, record.status]
  if (created !== undefined) parts.push(`created ${created} d ago`)
  if (closed !== undefined) parts.push(`resolved ${closed} d ago`)
  else if (updated !== undefined) parts.push(`updated ${updated} d ago`)
  return parts.join(' · ')
}
