import type { Ctx } from './script'

/**
 * The claude.ai connectors that serve Jira, in the order that a call tries them. The V2
 * connector replaced the V1 connector, and a person has one or the other, so a call tries the
 * V2 server and falls through to the V1 server when no tool is connected under the first name.
 * The dialect says which forms of the operations the server takes.
 */
export type Connector = { server: string; dialect: 'v1' | 'v2' }
export const CONNECTORS: readonly Connector[] = [
  { server: 'claude.ai Atlassian MCP', dialect: 'v2' },
  { server: 'claude.ai Atlassian', dialect: 'v1' },
]

/** What the engine says when no tool is connected under a server name. */
const NOT_CONNECTED = /no connected MCP tool/i

/** The operations that the V2 server serves through `executeRead` and not as tools of their own. */
const V2_READS: Readonly<Record<string, string>> = {
  getJiraProjectIssueTypesMetadata: 'listJiraProjectIssueTypesMetadata',
}

/** The tool and arguments that one server takes for an operation, which is named as the V1 server names it. */
function translate(dialect: Connector['dialect'], tool: string, args: Record<string, unknown>): { tool: string; args: Record<string, unknown> } {
  if (dialect === 'v1') return { tool, args }
  const read = V2_READS[tool]
  if (read !== undefined) {
    const { cloudId, ...inputs } = args
    return { tool: 'executeRead', args: { name: read, cloudId, inputs } }
  }
  // The V2 server reads `fields` as field IDs unless it is told that they are keys.
  if (tool === 'getJiraIssue' && args.fields !== undefined) return { tool, args: { ...args, fieldsByKeys: true } }
  return { tool, args }
}

/** The V2 server wraps the reply of an operation that is not a search in `{ data }`. The V1 server did not. */
function unwrap(json: unknown): unknown {
  const body = json as { data?: unknown; issues?: unknown } | null
  if (typeof body !== 'object' || body === null || Array.isArray(body)) return json
  return typeof body.data === 'object' && body.data !== null && body.issues === undefined ? body.data : json
}

export type ConnectorReason = 'unavailable' | 'tool_error' | 'file_unreadable'

/** A failure of the Jira connector. It always carries its reason, so a caller never reads it as an empty result. */
export class ConnectorError extends Error {
  constructor(
    readonly reason: ConnectorReason,
    message: string,
  ) {
    super(message)
    this.name = 'ConnectorError'
  }
}

export type Reply = { text: string; json: unknown | undefined; viaFile: boolean }

/**
 * The text that Claude Code returns in place of a result over about 25,000 tokens.
 * It must match the start of the reply. A Jira page can quote this sentence in a
 * description, and such a page is not a pointer.
 */
export const POINTER =
  /^(?:Error: result \([\d,]+ characters\) exceeds maximum allowed tokens\. Output has been saved to|<persisted-output>\s*Output too large \([^)]*\)\. Full output saved to:) (\S+\.txt)/

/** The time that the pauses of one dispatch may still take. Each pause draws from it. */
export type Pace = { leftMs: number }

/** One dispatch's retry settings: its pace, and how many retries with which pause (defaults 3 and 2000). */
export type Net = { pace: Pace; retries?: number; pauseMs?: number }

/**
 * A hook has 10 s of its own time, and a `$.clock.sleep` costs all of it. The pace
 * keeps the pauses of one dispatch inside that budget.
 */
export const TOOL_PACE_MS = 6000
export const GUARD_PACE_MS = 500
export const GUARD_PAUSE_MS = 500

export const newNet = (paceMs: number, retry: { retries?: number; pauseMs?: number } = {}): Net => ({
  pace: { leftMs: paceMs },
  ...retry,
})

const MESSAGE_LIMIT = 500

const clip = (text: string): string => (text.length > MESSAGE_LIMIT ? `${text.slice(0, MESSAGE_LIMIT)}…` : text)

const parse = (text: string): unknown | undefined => {
  try {
    return JSON.parse(text)
  } catch {
    return undefined
  }
}

async function once($: Ctx, tool: string, args: Record<string, unknown>): Promise<Reply> {
  let result
  let dialect: Connector['dialect'] = 'v1'
  let lastAbsent = ''
  for (const connector of CONNECTORS) {
    const call = translate(connector.dialect, tool, args)
    try {
      result = await $.mcp.call(connector.server, call.tool, call.args)
      dialect = connector.dialect
      break
    } catch (error) {
      const why = error instanceof Error ? error.message : String(error)
      if (NOT_CONNECTED.test(why)) {
        lastAbsent = why
        continue
      }
      throw new ConnectorError(
        'unavailable',
        `${tool} could not reach ${connector.server}: ${clip(why)}. The connector may be disconnected, or ANTHROPIC_API_KEY may be set in the environment, which disables the claude.ai connectors.`,
      )
    }
  }
  if (result === undefined) {
    const names = CONNECTORS.map(c => `"${c.server}"`).join(' or ')
    throw new ConnectorError(
      'unavailable',
      `${tool} could not reach the Atlassian connector: no tool is connected under ${names} (${clip(lastAbsent)}). The connector may be disconnected, or ANTHROPIC_API_KEY may be set in the environment, which disables the claude.ai connectors.`,
    )
  }

  const text = result.content
    .flatMap(block => (block.type === 'text' ? [block.text] : []))
    .join('\n')
  if (result.isError) throw new ConnectorError('tool_error', `${tool} returned an error: ${clip(text)}`)

  const pointer = POINTER.exec(text)
  let body = text
  let viaFile = false
  if (pointer !== null) {
    const path = pointer[1]!
    let saved: unknown
    try {
      saved = await $.fs.read(path)
    } catch (error) {
      const why = error instanceof Error ? error.message : String(error)
      throw new ConnectorError('file_unreadable', `${tool} saved its result to ${path}, and the mod could not read it: ${clip(why)}`)
    }
    if (typeof saved !== 'string') {
      throw new ConnectorError('file_unreadable', `${tool} saved its result to ${path}, and the file did not read as text`)
    }
    body = saved
    viaFile = true
  }

  const json = parse(body)
  if (dialect === 'v1') return { text: body, json, viaFile }
  const inner = unwrap(json)
  return inner === json ? { text: body, json, viaFile } : { text: JSON.stringify(inner), json: inner, viaFile }
}

/**
 * One Atlassian call. A rejection or an `isError` reply retries after a pause that
 * draws from `net.pace`. A spent pace, or the last retry, throws the ConnectorError of
 * the last failure. A result that Claude Code saved to a file is read from that file.
 */
export async function jira($: Ctx, tool: string, args: Record<string, unknown>, net: Net): Promise<Reply> {
  const retries = net.retries ?? 3
  const pauseMs = net.pauseMs ?? 2000
  let failure: ConnectorError | undefined

  for (let attempt = 0; attempt <= retries; attempt++) {
    if (failure !== undefined) {
      if (net.pace.leftMs < pauseMs) {
        throw new ConnectorError(failure.reason, `${failure.message} The retry budget is spent.`)
      }
      net.pace.leftMs -= pauseMs
      await $.clock.sleep(pauseMs)
    }
    try {
      return await once($, tool, args)
    } catch (error) {
      if (!(error instanceof ConnectorError) || error.reason === 'file_unreadable') throw error
      failure = error
    }
  }
  throw failure!
}
