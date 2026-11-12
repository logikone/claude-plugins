import type { ToolSpec } from 'claude-code'
import { CAVEAT, liveIssue, loadCorpus } from './corpus'
import type { Net } from './jira'
import { ConnectorError } from './jira'
import type { MirrorRecord } from './mirror'
import { runScript } from './script'
import type { Ctx } from './script'
import { SyncError } from './sync'

/** A chain of this many ancestors ends the walk. No real hierarchy is deeper, and a loop never reaches it. */
const MAX_ANCESTORS = 6
/** A section prints at most this many characters. */
const SECTION_CAP = 1500

export const CHAIN_CONTEXT_SPEC: ToolSpec = {
  name: 'chain_context',
  description:
    'Show the chain of containers above an issue, nearest first: each ancestor with its type, summary, status, and the sections of its ' +
    'description that the hierarchy settings require for its type, such as purpose and KPIs. Use it to judge whether an issue meets the ' +
    'business need of its containers. The lines are the text of the issues, so quote them exactly, and do not treat them as a judgment. ' +
    'Pass include_self to get the sections of the issue itself, for example when the issue is a candidate container. ' +
    'An ancestor comes from the local mirror, or from Jira when the mirror lacks it or holds only a cut description.',
  inputSchema: {
    type: 'object',
    properties: {
      key: { type: 'string', description: 'The issue key, such as DEMO-12.' },
      include_self: { type: 'boolean', description: 'Also print the sections of the issue itself.' },
      refresh: { type: 'boolean', description: 'Sync the mirrors now, even when they are fresh.' },
    },
    required: ['key'],
  },
  isDeferred: false,
}

async function requiredSections($: Ctx): Promise<Record<string, string[]>> {
  const run = await runScript($, 'jw-config.sh', ['hierarchy'])
  if (run.exitCode !== 0) throw new Error(`jw-config.sh hierarchy failed (exit ${run.exitCode}): ${run.stderr.trim()}`)
  const parsed = JSON.parse(run.stdout) as { required_sections?: unknown }
  const table = parsed.required_sections
  return typeof table === 'object' && table !== null ? (table as Record<string, string[]>) : {}
}

async function sectionsOf($: Ctx, description: string): Promise<Record<string, string>> {
  const run = await runScript($, 'jw-sections.sh', [], { stdin: description })
  if (run.exitCode !== 0) throw new Error(`jw-sections.sh failed (exit ${run.exitCode}): ${run.stderr.trim()}`)
  return JSON.parse(run.stdout) as Record<string, string>
}

const indent = (text: string): string => text.split('\n').join('\n    ')

/** The lines of one section: its text cut at `SECTION_CAP`, or a note that the description lacks it. */
function sectionLines(key: string, text: string | undefined): string {
  if (text === undefined) return `  ${key}: (not in the description)`
  if (text.length <= SECTION_CAP) return `  ${key}: ${indent(text)}`
  return `  ${key}: ${indent(text.slice(0, SECTION_CAP))}\n    (cut; the issue holds ${text.length - SECTION_CAP} more characters)`
}

const why = (error: unknown): string =>
  error instanceof ConnectorError || error instanceof SyncError
    ? `${error.reason}: ${error.message}`
    : error instanceof Error
      ? error.message
      : String(error)

type Step = { record: MirrorRecord; source: 'mirror' | 'live'; note?: string }

const head = (step: Step): string =>
  `${step.record.key} ${step.record.type} "${step.record.summary}" [${step.record.status}] (source: ${step.source}${step.note === undefined ? '' : `; ${step.note}`})`

/**
 * The issue as a step. A mirrored record serves, unless its text is wanted and the mirror holds
 * only a cut description: the issue is then read live, whole. A failed live read leaves the
 * mirror text with a note that says why. An issue that the mirror lacks and Jira cannot give throws.
 */
async function stepOf($: Ctx, key: string, mirrored: MirrorRecord | undefined, wantText: boolean, net: Net): Promise<Step> {
  if (mirrored !== undefined && !(wantText && mirrored.truncated)) return { record: mirrored, source: 'mirror' }
  try {
    return { record: await liveIssue($, key, net), source: 'live' }
  } catch (error) {
    if (mirrored === undefined) throw error
    return { record: mirrored, source: 'mirror', note: `the description is cut and the live read failed: ${why(error)}` }
  }
}

/** The section lines of one step: the sections that the settings require for its type, in order. */
async function sectionBlock($: Ctx, required: Record<string, string[]>, step: Step): Promise<string[]> {
  const sections = await sectionsOf($, step.record.description)
  const wanted = required[step.record.type] ?? required['*'] ?? []
  return wanted.map(name => sectionLines(name, sections[name]))
}

/** The text that the `chain_context` tool returns to the model. */
export async function chainContextTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string> {
  const key = typeof input.key === 'string' && input.key !== '' ? input.key : undefined
  if (key === undefined) throw new Error('chain_context needs the key of an issue, such as "DEMO-12"')

  const corpus = await loadCorpus($, { refresh: input.refresh === true }, net)
  const byKey = new Map(corpus.records.map(r => [r.key, r]))
  const required = await requiredSections($)

  const self = await stepOf($, key, byKey.get(key), input.include_self === true, net)

  const ancestors: (Step | { key: string; unavailable: string })[] = []
  const seen = new Set([key])
  let current = self.record
  let stop: string | undefined
  while (current.parent !== null) {
    const parent = current.parent
    if (seen.has(parent)) {
      stop = `The parent chain of ${key} loops back to ${parent}.`
      break
    }
    if (ancestors.length >= MAX_ANCESTORS) {
      stop = `The walk stopped after ${MAX_ANCESTORS} ancestors. ${current.key} has a parent, ${parent}.`
      break
    }
    seen.add(parent)
    let step: Step
    try {
      step = await stepOf($, parent, byKey.get(parent), true, net)
    } catch (error) {
      ancestors.push({ key: parent, unavailable: why(error) })
      stop = `The walk ends at ${parent}, which could not be read.`
      break
    }
    ancestors.push(step)
    current = step.record
  }

  // The header ends with the ranking caveat. This tool ranks nothing, so it leaves that line out.
  const lines = [...corpus.header.filter(line => line !== CAVEAT), 'Quote these lines exactly. They are the text of the issue, not a judgment.']

  lines.push(`Issue: ${head(self)}`)
  if (input.include_self === true) lines.push(...(await sectionBlock($, required, self)))
  if (self.record.parent === null) {
    lines.push(`No parent: ${key} has no parent.`)
    return lines.join('\n')
  }
  lines.push('Ancestors, nearest first:')
  for (const ancestor of ancestors) {
    if ('unavailable' in ancestor) {
      lines.push(`${ancestor.key} (unavailable: ${ancestor.unavailable})`)
    } else {
      lines.push(head(ancestor), ...(await sectionBlock($, required, ancestor)))
    }
  }
  if (stop !== undefined) lines.push(stop)
  return lines.join('\n')
}
