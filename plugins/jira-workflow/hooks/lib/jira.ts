import type { Ctx } from './script'

/** The claude.ai connector that serves Jira. Every Atlassian call names it. */
export const SERVER = 'claude.ai Atlassian'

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
  /^Error: result \([\d,]+ characters\) exceeds maximum allowed tokens\. Output has been saved to (\S+\.txt)/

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

const once = async ($: Ctx, tool: string, args: Record<string, unknown>): Promise<Reply> => {
  let result
  try {
    result = await $.mcp.call(SERVER, tool, args)
  } catch (error) {
    const why = error instanceof Error ? error.message : String(error)
    throw new ConnectorError(
      'unavailable',
      `${tool} could not reach ${SERVER}: ${clip(why)}. The connector may be disconnected, or ANTHROPIC_API_KEY may be set in the environment, which disables the claude.ai connectors.`,
    )
  }

  const text = result.content
    .flatMap(block => (block.type === 'text' ? [block.text] : []))
    .join('\n')
  if (result.isError) throw new ConnectorError('tool_error', `${tool} returned an error: ${clip(text)}`)

  const pointer = POINTER.exec(text)
  if (pointer === null) return { text, json: parse(text), viaFile: false }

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
  return { text: saved, json: parse(saved), viaFile: true }
}

/**
 * One Atlassian call. A rejection or an `isError` reply retries after a pause that
 * draws from `net.pace`. A spent pace, or the last retry, throws the ConnectorError of
 * the last failure. A result that Claude Code saved to a file is read from that file.
 */
export const jira = async ($: Ctx, tool: string, args: Record<string, unknown>, net: Net): Promise<Reply> => {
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
