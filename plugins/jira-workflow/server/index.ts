import { createInterface } from 'node:readline'
import { dirname, basename, join } from 'node:path'
import { realpath, readFile } from 'node:fs/promises'
import { isDeepStrictEqual } from 'node:util'
import { begin, failure, resume } from './bridge'
import { privateWrite, runtime, tempPrefix } from './runtime'
import { preflight } from './guard'
import { scheduleSpecs, runSchedule, startSchedules } from './schedules'
import { ISSUE_TYPES_SPEC, issueTypesTool } from '../hooks/lib/issue-types'
import { REVIEW_FETCH_SPEC, reviewFetchTool } from '../hooks/lib/review-fetch'
import { SIMILAR_SPEC, similarIssuesTool } from '../hooks/lib/similar'
import { PARENT_CANDIDATES_SPEC, parentCandidatesTool } from '../hooks/lib/parents'
import { CHAIN_CONTEXT_SPEC, chainContextTool } from '../hooks/lib/chain'
import { SUPERSEDED_SPEC, supersededScanTool } from '../hooks/lib/superseded'
import { serve } from '../hooks/lib/tools'

const operations = [
  [ISSUE_TYPES_SPEC, issueTypesTool], [REVIEW_FETCH_SPEC, reviewFetchTool],
  [SIMILAR_SPEC, similarIssuesTool], [PARENT_CANDIDATES_SPEC, parentCandidatesTool],
  [CHAIN_CONTEXT_SPEC, chainContextTool], [SUPERSEDED_SPEC, supersededScanTool],
] as const
const schemas = operations.map(([spec]) => ({
  name: spec.name,
  description: spec.description + ' On needs_atlassian, run the named host read and call this tool again with bridge.',
  inputSchema: { type: 'object', properties: {
    ...spec.inputSchema.properties,
    ...(spec.name === 'issue_types' ? { validate_create: { type: 'string', description: 'Check this proposed issue type before create. Returns a guard decision.' } } : {}),
    bridge: { type: 'object', properties: { token: { type: 'string' }, result: {}, error: { type: 'string' } },
      required: ['token'], description: 'Resume a requested read with the token and either its Jira JSON result or an error message.' },
  } },
}))

function object(input: unknown): input is Record<string, any> {
  return typeof input === 'object' && input !== null && !Array.isArray(input)
}

/** Only resume review state produced by this tool in this workspace. */
async function validatePrevious(previous: unknown, project: unknown, cloudId: unknown) {
  if (!object(previous) || typeof previous.workdir !== 'string') throw new Error('Pass the complete earlier review_fetch failure')
  const dir = previous.workdir
  if (dirname(dir) !== dirname(tempPrefix) || !basename(dir).startsWith(basename(tempPrefix)) || await realpath(dir) !== join(await realpath(dirname(dir)), basename(dir))) {
    throw new Error('Invalid review_fetch work directory')
  }
  const saved = JSON.parse(await readFile(join(dir, 'continuation.json'), 'utf8'))
  if (!isDeepStrictEqual(saved, { cwd: process.cwd(), project, cloudId: cloudId ?? null, previous })) {
    throw new Error('The review_fetch failure belongs to another call or workspace')
  }
}

function call(name: string, input: Record<string, unknown>) {
  if (scheduleSpecs.some(spec => spec.name === name)) {
    return Promise.resolve().then(() => runSchedule(name, input)).then(
      value => ({ content: [{ type: 'text', text: JSON.stringify(value) }] }), failure,
    )
  }
  const op = operations.find(([spec]) => spec.name === name)
  if (!op) return failure('Unknown Jira workflow tool: ' + name)
  if ('bridge' in input) return object(input.bridge) ? resume(name, input.bridge) : failure('bridge must be an object')
  return begin(name, async read => {
    const ctx = runtime(process.cwd(), read)
    const answer = await serve(ctx, async net => {
      if (name === 'issue_types' && 'validate_create' in input) {
        if (typeof input.project !== 'string' || !input.project || typeof input.validate_create !== 'string' || !input.validate_create.trim()) {
          throw new Error('A create preflight needs a project and a proposed issue type')
        }
        return JSON.stringify(await preflight(ctx, { project: input.project, type: input.validate_create,
          cloudId: typeof input.cloud_id === 'string' ? input.cloud_id : undefined }))
      }
      if (name === 'review_fetch' && input.previous !== undefined) await validatePrevious(input.previous, input.project, input.cloud_id)
      const outcome = await op[1](ctx, input, net)
      if (name === 'review_fetch' && typeof outcome !== 'string' && outcome.isError) {
        const previous = JSON.parse(outcome.text)
        if (previous.workdir) await privateWrite(join(previous.workdir, 'continuation.json'), JSON.stringify({
          cwd: process.cwd(), project: input.project, cloudId: input.cloud_id ?? null, previous,
        }))
      }
      return outcome
    })
    return { content: answer.result, ...('isError' in answer ? { isError: true } : {}) }
  })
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
      reply(id, { result: await call(params.name, params.arguments ?? {}) })
    }
    else if (method === 'tools/call') error(id, -32602, 'Invalid tool call parameters')
    else error(id, -32601, 'Method not found')
  } catch (e) { error(id, -32603, e instanceof Error ? e.message : String(e)) }
}

for await (const line of createInterface({ input: process.stdin, crlfDelay: Infinity })) {
  if (line.trim()) await dispatch(line)
}
