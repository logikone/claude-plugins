import { ConnectorError } from './jira'
import type { Ctx } from './script'
import { plain } from './text'

// The mirror: a person's copy of the issues of one Jira project. It lives in the Claude
// config directory, outside every repo, so every repo and worktree of that person shares
// it. It is derived data, and Jira stays the record. A sync writes a new generation of
// shards, then `meta.json`, and keeps the previous generation, so a reader that holds the
// old `meta.json` still finds its shards.

export type Category = 'new' | 'indeterminate' | 'done' | null

export type MirrorRecord = {
  key: string
  project: string
  type: string
  level: number
  status: string
  category: Category
  resolution: string | null
  resolved: string | null
  summary: string
  description: string
  truncated: boolean
  labels: string[]
  parent: string | null
  created: string | null
  updated: string | null
}

/** A later release that changes the record shape raises this, and an old mirror then reads as absent. */
export const SCHEMA = 1

export type MirrorMeta = {
  schema: number
  project: string
  generation: string
  syncedAt: string
  watermark: string | null
  count: number
  shards: string[]
  mode: 'full' | 'incremental'
  fetched: number
}

export const DESCRIPTION_CAP = 4000
export const SHARD_BYTES = 900 * 1024
export const MIRROR_SUBDIR = 'jira-workflow/mirror'

const segment = (value: string): string => value.replace(/[^A-Za-z0-9._-]/g, '_')

/** The directory that holds every mirror, under the Claude config directory. */
async function mirrorRoot($: Ctx): Promise<string> {
  const configured = await $.env.get('CLAUDE_CONFIG_DIR')
  let base: string
  if (configured !== undefined && configured !== '') {
    base = configured
  } else {
    const home = await $.env.get('HOME')
    if (home === undefined || home === '') {
      throw new Error('cannot find the Claude config directory: HOME and CLAUDE_CONFIG_DIR are unset')
    }
    base = `${home}/.claude`
  }
  return `${base}/${MIRROR_SUBDIR}`
}

/** The directory of one project's mirror, under the mirror root and the cloud ID. */
export async function mirrorDir($: Ctx, cloudId: string, project: string): Promise<string> {
  return `${await mirrorRoot($)}/${segment(cloudId)}/${segment(project)}`
}

/**
 * The mirror holds the text of tickets, so it must never reach a commit. The Claude config
 * directory can be a git repository, which has no rule for this directory. A `.gitignore` of
 * `*` in the mirror root makes the mirror ignore itself, with no help from any other file.
 * An existing file stays as it is.
 */
async function ignoreMirror($: Ctx): Promise<void> {
  const path = `${await mirrorRoot($)}/.gitignore`
  if (!(await $.fs.exists(path))) await $.fs.write(path, '*\n')
}

const object = (value: unknown): Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : {}
const text = (value: unknown): string | null => (typeof value === 'string' ? value : null)

const CATEGORY_NAMES: Record<string, Category> = { 'to do': 'new', 'in progress': 'indeterminate', done: 'done' }

/** The category key, else the category name, else a status named Done: `cat` in `jw-review.jq`. */
function categoryOf(status: Record<string, unknown>): Category {
  const category = object(status.statusCategory)
  const key = (text(category.key) ?? '').toLowerCase()
  if (key === 'new' || key === 'indeterminate' || key === 'done') return key
  const named = CATEGORY_NAMES[(text(category.name) ?? '').toLowerCase()]
  if (named !== undefined) return named
  return (text(status.name) ?? '').toLowerCase() === 'done' ? 'done' : null
}

/**
 * A record of one search node. A node with no key, no type, or no level is an error, never a
 * guess. A description over `cap` characters is cut and marked. A live read passes `Infinity`.
 */
export function toRecord(
  node: unknown,
  project: string,
  levels: ReadonlyMap<string, number>,
  cap: number = DESCRIPTION_CAP,
): MirrorRecord {
  const n = object(node)
  const key = text(n.key)
  if (key === null || key === '') throw new ConnectorError('tool_error', 'a search node has no issue key')
  const fields = object(n.fields)
  const issueType = object(fields.issuetype)
  const type = text(issueType.name)
  if (type === null || type === '') throw new ConnectorError('tool_error', `${key} has no issue type`)
  const level = typeof issueType.hierarchyLevel === 'number' ? issueType.hierarchyLevel : levels.get(type)
  if (level === undefined) throw new ConnectorError('tool_error', `no hierarchy level is known for ${key} of type ${type}`)

  const status = object(fields.status)
  const full = plain(fields.description)
  let description = full
  if (full.length > cap) {
    description = full.slice(0, cap)
    const last = description.charCodeAt(description.length - 1)
    if (last >= 0xd800 && last <= 0xdbff) description = description.slice(0, -1)
  }
  return {
    key,
    project,
    type,
    level,
    status: text(status.name) ?? 'Unknown',
    category: categoryOf(status),
    resolution: text(object(fields.resolution).name),
    resolved: text(fields.resolutiondate),
    summary: text(fields.summary) ?? '',
    description,
    truncated: full.length > cap,
    labels: Array.isArray(fields.labels) ? fields.labels.filter((l): l is string => typeof l === 'string') : [],
    parent: text(object(fields.parent).key),
    created: text(fields.created),
    updated: text(fields.updated),
  }
}

const keyNumber = (key: string): number => Number(key.slice(key.lastIndexOf('-') + 1))

/** JSONL shards, one record a line, sorted by key number, each under `SHARD_BYTES` of UTF-8. */
export function packShards(records: readonly MirrorRecord[]): string[] {
  const sorted = [...records].sort((a, b) => keyNumber(a.key) - keyNumber(b.key) || (a.key < b.key ? -1 : 1))
  const encoder = new TextEncoder()
  const shards: string[] = []
  let current: string[] = []
  let size = 0
  for (const record of sorted) {
    const line = `${JSON.stringify(record)}\n`
    const lineBytes = encoder.encode(line).length
    if (current.length > 0 && size + lineBytes > SHARD_BYTES) {
      shards.push(current.join(''))
      current = []
      size = 0
    }
    current.push(line)
    size += lineBytes
  }
  if (current.length > 0) shards.push(current.join(''))
  return shards
}

const SHARD_NAME = /^g(\d+)-\d+\.jsonl$/

/** The generation of the meta file at `path`, or `undefined` when there is none or it does not parse. A write never fails for an old meta. */
async function previousGeneration($: Ctx, path: string): Promise<number | undefined> {
  try {
    if (!(await $.fs.exists(path))) return undefined
    const generation = Number(object(JSON.parse(String(await $.fs.read(path)))).generation)
    return Number.isFinite(generation) ? generation : undefined
  } catch {
    return undefined
  }
}

/**
 * Write a new generation. The shards go first, then `meta.json`, so a crash before `meta.json`
 * leaves the old mirror whole. The previous generation stays, and every older one goes. A shard
 * of a newer generation stays too: another session may have written it and not yet published it.
 * With no readable previous meta, nothing goes.
 */
export async function writeMirror(
  $: Ctx,
  cloudId: string,
  project: string,
  records: readonly MirrorRecord[],
  meta: { now: number; watermark: string | null; mode: 'full' | 'incremental'; fetched: number },
): Promise<MirrorMeta> {
  const dir = await mirrorDir($, cloudId, project)
  await ignoreMirror($)
  const previous = await previousGeneration($, `${dir}/meta.json`)
  const generation = String(meta.now)
  const shards = packShards(records)
  const names = shards.map((_, i) => `g${generation}-${i}.jsonl`)
  for (let i = 0; i < shards.length; i++) await $.fs.write(`${dir}/${names[i]}`, shards[i]!)

  const written: MirrorMeta = {
    schema: SCHEMA,
    project,
    generation,
    syncedAt: new Date(meta.now).toISOString(),
    watermark: meta.watermark,
    count: records.length,
    shards: names,
    mode: meta.mode,
    fetched: meta.fetched,
  }
  await $.fs.write(`${dir}/meta.json`, JSON.stringify(written))

  if (previous !== undefined) {
    const stale = (await $.fs.list(dir))
      .filter(entry => Number(SHARD_NAME.exec(entry.name)?.[1] ?? Infinity) < previous)
      .map(entry => `${dir}/${entry.name}`)
    if (stale.length > 0) await $.process.run(['rm', '-f', ...stale])
  }
  return written
}

function metaOf(value: unknown, project: string): MirrorMeta {
  const m = object(value)
  const ok =
    typeof m.project === 'string' &&
    typeof m.generation === 'string' &&
    typeof m.syncedAt === 'string' &&
    (m.watermark === null || typeof m.watermark === 'string') &&
    typeof m.count === 'number' &&
    Array.isArray(m.shards) &&
    m.shards.every(s => typeof s === 'string') &&
    (m.mode === 'full' || m.mode === 'incremental') &&
    typeof m.fetched === 'number'
  if (!ok) throw new Error(`the mirror meta of ${project} is not valid`)
  return m as unknown as MirrorMeta
}

/**
 * The mirror of one project, or `undefined` when none exists or its schema is not this one.
 * A meta that does not parse, a shard that is missing or does not parse, or a record count
 * that differs from the meta throws. A corrupt mirror never reads as an empty one.
 */
export async function readMirror(
  $: Ctx,
  cloudId: string,
  project: string,
): Promise<{ meta: MirrorMeta; records: MirrorRecord[] } | undefined> {
  const dir = await mirrorDir($, cloudId, project)
  if (!(await $.fs.exists(`${dir}/meta.json`))) return undefined
  const raw: unknown = JSON.parse(String(await $.fs.read(`${dir}/meta.json`)))
  if (object(raw).schema !== SCHEMA) return undefined
  const meta = metaOf(raw, project)

  const records: MirrorRecord[] = []
  for (const name of meta.shards) {
    let body: unknown
    try {
      body = await $.fs.read(`${dir}/${name}`)
    } catch (error) {
      throw new Error(`the mirror shard ${name} of ${project} cannot be read: ${error instanceof Error ? error.message : String(error)}`)
    }
    for (const line of String(body).split('\n')) {
      if (line === '') continue
      try {
        records.push(JSON.parse(line) as MirrorRecord)
      } catch {
        throw new Error(`the mirror shard ${name} of ${project} holds a line that is not JSON`)
      }
    }
  }
  if (records.length !== meta.count) {
    throw new Error(`the mirror of ${project} holds ${records.length} records, and its meta says ${meta.count}`)
  }
  return { meta, records }
}
