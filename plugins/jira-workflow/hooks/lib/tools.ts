import type { ToolSpec } from 'claude-code'
import { configured } from './cache'
import { ConnectorError, newNet, TOOL_PACE_MS } from './jira'
import type { Net } from './jira'
import type { Ctx } from './script'

export type TextBlocks = { type: 'text'; text: string }[]

/** A tool result for the engine: an array of text blocks, never `{ content, isError }`. */
export type ToolOutcome = { result: TextBlocks } | { result: TextBlocks; isError: true }

/** One text block. The engine rejects a result of any other shape, and `claude plugin test` cannot tell. */
export function text(value: string): TextBlocks {
  return [{ type: 'text', text: value }]
}

function failure(message: string): ToolOutcome {
  return { result: text(message), isError: true }
}

/** Register the model-callable tools of this plugin. They are listed as `mcp__jira-workflow__<name>`. */
export async function registerTools($: Ctx, specs: readonly ToolSpec[]): Promise<void> {
  for (const spec of specs) await $.tool.register(spec)
}

/** What `work` returns: the text for the model, or the text with `isError` set for a failure it reports itself. */
export type Answer = string | { text: string; isError?: true }

/**
 * Serve one call of a tool. `work` gets a fresh pace for the call and returns the
 * text for the model. A repo without `.jira-workflow.json` gets an error and no work.
 * Every failure becomes an `isError` result with its reason, so the engine never
 * ends a call in an error with no status.
 *
 * `work` is a closure over the hook's own `$`. The engine refuses a `$` that is
 * passed to a callback, so this function never hands `$` to `work`.
 */
export async function serve($: Ctx, work: (net: Net) => Promise<Answer>): Promise<ToolOutcome> {
  try {
    const gate = await configured($)
    if (!gate.ok) return failure(`no .jira-workflow.json at ${gate.root}; run jira-setup`)
    const answer = await work(newNet(TOOL_PACE_MS))
    if (typeof answer === 'string') return { result: text(answer) }
    return answer.isError === true ? failure(answer.text) : { result: text(answer.text) }
  } catch (error) {
    if (error instanceof ConnectorError) return failure(`${error.reason}: ${error.message}`)
    return failure(error instanceof Error ? error.message : String(error))
  }
}
