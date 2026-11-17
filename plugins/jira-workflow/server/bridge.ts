import { randomUUID } from 'node:crypto'
import { HostReadError, type HostRead } from './runtime'

const READS = new Set(['getAccessibleAtlassianResources', 'executeRead', 'searchJiraIssuesUsingJql', 'getJiraIssue'])
const EXPIRY_MS = 10 * 60 * 1000
type Result = { content: { type: 'text'; text: string }[]; isError?: boolean }
const message = (value: unknown) => value instanceof Error ? value.message : String(value)
export const failure = (why: unknown): Result => ({ isError: true, content: [{ type: 'text', text: message(why) }] })
type Resume = { name: string; thread?: string; accept: (input: Record<string, unknown>) => Promise<Result> }
const pending = new Map<string, Resume>()

/** Continue the exact invocation that requested this read. A token can submit one reply. */
export function resume(name: string, input: Record<string, unknown>, thread?: string) {
  const token = input.token
  const entry = typeof token === 'string' ? pending.get(token) : undefined
  if (!entry || entry.name !== name) return failure('Unknown, expired or already used bridge token for ' + name)
  if (entry.thread && thread && entry.thread !== thread) return failure('The bridge token belongs to another Codex thread')
  if (Object.hasOwn(input, 'result') === Object.hasOwn(input, 'error') || ('error' in input && typeof input.error !== 'string')) {
    return failure('Supply one bridge result or one error string')
  }
  pending.delete(token as string)
  return entry.accept(input)
}

/** Pause at each Jira read and return its arguments to the agent through the current MCP call. */
export function begin(name: string, work: (read: HostRead) => Promise<Result>, thread?: string): Promise<Result> {
  let deliver: (result: Result) => void
  const next = () => new Promise<Result>(resolve => { deliver = resolve })
  const first = next()
  let expired = false
  const read: HostRead = (tool, args) => new Promise((resolve, reject) => {
    if (expired || pending.size >= 64 || !READS.has(tool) || (tool === 'executeRead' && args.name !== 'listJiraProjectIssueTypesMetadata')) {
      reject(new Error('The Jira read is unavailable. Restart the workflow tool call.'))
      return
    }
    const token = randomUUID()
    const timeout = setTimeout(() => {
      expired = true
      pending.delete(token)
      reject(new Error('The host did not answer the Jira read in ten minutes'))
    }, EXPIRY_MS)
    timeout.unref()
    pending.set(token, { name, thread, accept(input) {
      clearTimeout(timeout)
      const reply = next()
      if ('error' in input) reject(new HostReadError(String(input.error)))
      else resolve(input.result)
      return reply
    } })
    const request = { status: 'needs_atlassian', token, tool: 'mcp__codex_apps__atlassian_' + tool.toLowerCase(), arguments: args }
    deliver({ content: [{ type: 'text', text: JSON.stringify(request) }] })
  })
  void work(read).then(result => deliver(result), error => deliver(failure(error)))
  return first
}
