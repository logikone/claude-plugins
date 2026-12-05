import { createInterface } from 'node:readline'
import { dirname, basename, join } from 'node:path'
import { lstat, readFile, readdir, realpath, rename, rm } from 'node:fs/promises'
import { randomUUID } from 'node:crypto'
import { isDeepStrictEqual } from 'node:util'
import { begin, failure, resume } from './bridge'
import { digest, privateWrite, reviewRoot, runtime, stateRoot } from './runtime'
import { runScript } from '../hooks/lib/script'
import type { Failure } from '../hooks/lib/review-fetch'
import { preflight } from './guard'
import { scheduleSpecs, runSchedule, startSchedules } from './schedules'
import { ISSUE_TYPES_SPEC, issueTypesTool } from '../hooks/lib/issue-types'
import { REVIEW_FETCH_SPEC, reviewFetchTool } from '../hooks/lib/review-fetch'
import { SIMILAR_SPEC, similarIssuesTool } from '../hooks/lib/similar'
import { PARENT_CANDIDATES_SPEC, parentCandidatesTool } from '../hooks/lib/parents'
import { CHAIN_CONTEXT_SPEC, chainContextTool } from '../hooks/lib/chain'
import { SUPERSEDED_SPEC, supersededScanTool } from '../hooks/lib/superseded'
import { BRIEF_SPEC, issueBriefTool } from '../hooks/lib/brief'
import { serve } from '../hooks/lib/tools'

const operations = [
  [ISSUE_TYPES_SPEC, issueTypesTool], [REVIEW_FETCH_SPEC, reviewFetchTool],
  [SIMILAR_SPEC, similarIssuesTool], [PARENT_CANDIDATES_SPEC, parentCandidatesTool],
  [CHAIN_CONTEXT_SPEC, chainContextTool], [SUPERSEDED_SPEC, supersededScanTool],
  [BRIEF_SPEC, issueBriefTool],
] as const
const schemas = operations.map(([spec]) => ({
  name: spec.name,
  description: spec.description + ' On needs_atlassian, run the named host read and call this tool again with bridge.',
  inputSchema: { type: 'object', properties: {
    ...spec.inputSchema.properties,
    ...(spec.name === 'issue_types' ? { thread: { type: 'string', description: 'Current Codex thread ID for create validation.' }, validate_create: { type: 'string', description: 'Check this proposed issue type before create. Returns a guard decision.' } } : {}),
    bridge: { type: 'object', properties: { token: { type: 'string' }, result: {}, error: { type: 'string' } },
      required: ['token'], description: 'Resume a requested read with the token and either its Jira JSON result or an error message.' },
  } },
}))

function object(input: unknown): input is Record<string, any> {
  return typeof input === 'object' && input !== null && !Array.isArray(input)
}

const uuid = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i
const nonResumable = new Set(['cursor_repeat', 'no_new_keys', 'page_bound'])

function recordPath(scope: string[], token: string) {
  return join(stateRoot, 'continuations', digest([...scope, token]))
}

/** Store the authoritative status separately from the files consumed by the review. */
async function recordFailure(previous: Failure, scope: string[]) {
  if (!previous.workdir || nonResumable.has(previous.reason)) return previous
  const token = randomUUID()
  await privateWrite(recordPath(scope, token), JSON.stringify(previous))
  return { ...previous, resume_token: token }
}

async function validateArtifacts(status: Failure) {
  const root = await realpath(reviewRoot)
  const dir = status.workdir
  if (dirname(dir) !== root || !/^tmp\.[A-Za-z0-9]+$/.test(basename(dir)) || await realpath(dir) !== dir) {
    throw new Error('Invalid review_fetch work directory')
  }
  const stat = await lstat(dir)
  if (!stat.isDirectory() || (stat.mode & 0o077) !== 0) throw new Error('The review directory must be private')
  const files = new Set(await readdir(dir))
  for (const name of files) {
    const entry = await lstat(join(dir, name))
    if (!entry.isFile() || entry.nlink !== 1) throw new Error('The review directory contains an invalid artifact')
  }
  for (const { path } of status.saved) {
    if (dirname(path) !== dir || !files.has(basename(path))) throw new Error('Invalid saved review page')
  }
}

/** Claim the private record before reading any review artifact. Each failed retry issues a new token. */
async function consumePrevious(input: unknown, scope: string[]) {
  if (!object(input) || typeof input.resume_token !== 'string' || !uuid.test(input.resume_token)) {
    throw new Error('Pass the complete earlier review_fetch failure with its resume_token')
  }
  const path = recordPath(scope, input.resume_token)
  const claim = path + '.' + randomUUID()
  try {
    await rename(path, claim)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error
    throw new Error('Unknown or used review_fetch token for this workspace, site and project')
  }
  try {
    const status = JSON.parse(await readFile(claim, 'utf8')) as Failure
    const { resume_token: _, ...offered } = input
    if (!isDeepStrictEqual(offered, status)) throw new Error('The review_fetch failure changed after its creation')
    await validateArtifacts(status)
    return status
  } finally {
    await rm(claim, { force: true })
  }
}

function call(name: string, input: Record<string, unknown>, hostThread?: string) {
  if (hostThread && (name === 'session_schedule' || (name === 'issue_types' && 'validate_create' in input))) {
    if (input.thread !== undefined && input.thread !== hostThread) return failure('The requested thread differs from the current Codex thread')
    input = { ...input, thread: hostThread }
  }
  if (scheduleSpecs.some(spec => spec.name === name)) {
    return Promise.resolve().then(() => runSchedule(name, input)).then(
      value => ({ content: [{ type: 'text', text: JSON.stringify(value) }] }), failure,
    )
  }
  const op = operations.find(([spec]) => spec.name === name)
  if (!op) return failure('Unknown Jira workflow tool: ' + name)
  if ('bridge' in input) return object(input.bridge) ? resume(name, input.bridge, hostThread) : failure('bridge must be an object')
  const thread = hostThread ?? (name === 'issue_types' && 'validate_create' in input && typeof input.thread === 'string' ? input.thread : undefined)
  return begin(name, async read => {
    const site = typeof input.cloud_id === 'string' ? input.cloud_id : undefined
    let hostError = false
    let activeSite = site
    const ctx = runtime(process.cwd(), (tool, args) => {
      if (typeof args.cloudId === 'string') activeSite = args.cloudId
      return read(tool, args)
    }, {
      review: name === 'review_fetch', onHostError: failed => { hostError = failed },
    })
    const answer = await serve(ctx, async net => {
      if (name === 'issue_types' && 'validate_create' in input) {
        if (typeof input.project !== 'string' || !input.project || typeof input.validate_create !== 'string' || !input.validate_create.trim()) {
          throw new Error('A create preflight needs a project and a proposed issue type')
        }
        if (!site || typeof input.thread !== 'string' || !input.thread.trim()) {
          throw new Error('A create preflight needs cloud_id and the current Codex thread')
        }
        return JSON.stringify(await preflight(ctx, { project: input.project, type: input.validate_create, cloudId: site }, input.thread, () => hostError))
      }
      if (name !== 'review_fetch') return op[1](ctx, input, net)
      if (typeof input.project !== 'string' || !input.project) throw new Error('review_fetch needs a project key')
      const scope = async () => {
        const cloudId = activeSite || (await runScript(ctx, 'jw-cache.sh', ['cloud-id', 'get'])).stdout.trim()
        return cloudId ? [process.cwd(), cloudId, input.project as string] : undefined
      }
      let previous
      if (input.previous !== undefined) {
        const savedScope = await scope()
        if (!savedScope) throw new Error('Pass the original cloud_id to resume this review')
        previous = await consumePrevious(input.previous, savedScope)
        activeSite = savedScope[1]
      }
      const outcome = await reviewFetchTool(ctx, { ...input, cloud_id: activeSite, previous }, net)
      if (!outcome.isError) return outcome
      const savedScope = await scope()
      if (!savedScope) return outcome
      return { ...outcome, text: JSON.stringify(await recordFailure(JSON.parse(outcome.text), savedScope)) }
    })
    return { content: answer.result, ...('isError' in answer ? { isError: true } : {}) }
  }, thread)
}

const versions = ['2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05']
const reply = (id: unknown, payload: object) => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, ...payload }) + '\n')
const error = (id: unknown, code: number, message: string) => reply(id, { error: { code, message } })
let initialized = false

async function dispatch(line: string) {
  let req
  try { req = JSON.parse(line) } catch { error(null, -32700, 'Parse error'); return }
  if (!object(req) || req.jsonrpc !== '2.0' || typeof req.method !== 'string') {
    error(req?.id ?? null, -32600, 'Invalid Request'); return
  }
  if (!('id' in req)) return
  const { id, method, params } = req
  try {
    if (method === 'ping') reply(id, { result: {} })
    else if (method === 'initialize') {
      if (!initialized) await startSchedules()
      initialized = true
      reply(id, { result: { protocolVersion: versions.includes(params?.protocolVersion) ? params.protocolVersion : versions[0],
        capabilities: { tools: {} }, serverInfo: { name: 'jira-workflow', version: '1' } } })
    }
    else if (!initialized) error(id, -32002, 'Initialize the MCP connection first')
    else if (method === 'tools/list') reply(id, { result: { tools: [...schemas, ...scheduleSpecs] } })
    else if (method === 'tools/call' && typeof params?.name === 'string' && object(params.arguments ?? {})) {
      const thread = params._meta?.threadId
      reply(id, { result: await call(params.name, params.arguments ?? {}, typeof thread === 'string' && thread.trim() ? thread : undefined) })
    }
    else if (method === 'tools/call') error(id, -32602, 'Invalid tool call parameters')
    else error(id, -32601, 'Method not found')
  } catch (e) { error(id, -32603, e instanceof Error ? e.message : String(e)) }
}

for await (const line of createInterface({ input: process.stdin, crlfDelay: Infinity })) {
  if (line.trim()) await dispatch(line)
}
