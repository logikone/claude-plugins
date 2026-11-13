#!/usr/bin/env bun
// Offline retrieval eval for the ranking tools of the jira-workflow mod. It reads the local
// mirror, hides facts that the mirror holds (a parent link, the siblings of an issue, a known
// duplicate), and scores how well a ranking finds them again. It makes no Jira call.
//
//   bun dev/jira-workflow/eval/retrieval-eval.ts [options]
//
//   --variant NAME      rank with a variant of variants.ts. Repeat for more, or pass `all`. Default: bm25
//   --project KEY       one project. Repeat for more. Default: every mirrored project
//   --cloud-id ID       the Jira site. Default: the only one in the mirror
//   --config-dir DIR    the Claude config directory. Default: $CLAUDE_CONFIG_DIR, else ~/.claude
//   --task NAME         score one task: parent, sibling, or duplicate. Repeat for more. Default: every task with data
//   --pairs FILE        JSON array of [duplicate, original] issue keys, for the duplicate task
//   --sample N          score at most N evenly spaced cases per task, for a quick run
//   --slices            also cut the table by issue level and by description text
//   --misses N          show N cases per row where no relevant issue is in the top 10
//   --json              print the scores as JSON, not as a table
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { readMirror } from '../../../plugins/jira-workflow/hooks/lib/mirror'
import type { MirrorRecord } from '../../../plugins/jira-workflow/hooks/lib/mirror'
import type { Ctx } from '../../../plugins/jira-workflow/hooks/lib/script'
import { evaluate } from './evaluate'
import { KS, summarize } from './metrics'
import { formatMisses, formatReport, formatSlices } from './report'
import { VARIANTS } from './variants'

type Options = {
  variants: string[]
  projects: string[]
  cloudId?: string
  configDir: string
  pairs?: string
  slices: boolean
  misses: number
  sample?: number
  tasks: string[]
  json: boolean
}

function parseArgs(argv: readonly string[]): Options {
  const o: Options = {
    variants: [],
    projects: [],
    tasks: [],
    configDir: process.env.CLAUDE_CONFIG_DIR || `${homedir()}/.claude`,
    slices: false,
    misses: 0,
    json: false,
  }
  const value = (i: number): string => {
    const v = argv[i + 1]
    if (v === undefined || v.startsWith('--')) throw new Error(`${argv[i]} needs a value`)
    return v
  }
  for (let i = 0; i < argv.length; i++) {
    switch (argv[i]) {
      case '--variant': o.variants.push(value(i++)); break
      case '--project': o.projects.push(value(i++)); break
      case '--cloud-id': o.cloudId = value(i++); break
      case '--config-dir': o.configDir = value(i++); break
      case '--pairs': o.pairs = value(i++); break
      case '--misses': o.misses = Number(value(i++)); break
      case '--task': o.tasks.push(value(i++)); break
      case '--sample': o.sample = Number(value(i++)); break
      case '--slices': o.slices = true; break
      case '--json': o.json = true; break
      default: throw new Error(`unknown option ${argv[i]}`)
    }
  }
  if (!Number.isInteger(o.misses) || o.misses < 0) throw new Error('--misses needs a whole number of 0 or more')
  for (const task of o.tasks) if (!['parent', 'sibling', 'duplicate'].includes(task)) throw new Error(`no task ${task}. Known: parent, sibling, duplicate`)
  if (o.sample !== undefined && (!Number.isInteger(o.sample) || o.sample < 1)) throw new Error('--sample needs a whole number of 1 or more')
  for (const name of o.variants) if (name !== 'all' && VARIANTS[name] === undefined) throw new Error(`no variant ${name}. Known: ${Object.keys(VARIANTS).join(', ')}`)
  return o
}

const dirs = (path: string): string[] => readdirSync(path).filter(n => statSync(`${path}/${n}`).isDirectory()).sort()

/** The mirror reader of the mod, run over the real file system. */
const ctxOf = (configDir: string): Ctx =>
  ({
    env: { get: async (name: string) => (name === 'CLAUDE_CONFIG_DIR' ? configDir : process.env[name]) },
    fs: {
      exists: async (path: string) => existsSync(path),
      read: async (path: string) => readFileSync(path, 'utf8'),
    },
  }) as unknown as Ctx

async function load(o: Options): Promise<{ records: MirrorRecord[]; label: string }> {
  const root = `${o.configDir}/jira-workflow/mirror`
  if (!existsSync(root)) throw new Error(`no mirror at ${root}. Run a ranking tool in a configured repo to build one.`)
  const sites = dirs(root)
  const cloudId = o.cloudId ?? (sites.length === 1 ? sites[0]! : undefined)
  if (cloudId === undefined) throw new Error(`the mirror holds ${sites.length} sites (${sites.join(', ')}). Pass --cloud-id.`)
  const projects = o.projects.length > 0 ? o.projects : dirs(`${root}/${cloudId}`)
  const ctx = ctxOf(o.configDir)
  const records: MirrorRecord[] = []
  const parts: string[] = []
  for (const project of projects) {
    const mirror = await readMirror(ctx, cloudId, project)
    if (mirror === undefined) throw new Error(`the mirror of ${project} is missing or has another schema`)
    records.push(...mirror.records)
    parts.push(`${project} ${mirror.records.length} issues, synced ${mirror.meta.syncedAt}`)
  }
  return { records, label: parts.join('; ') }
}

function readPairs(path: string): [string, string][] {
  const raw: unknown = JSON.parse(readFileSync(path, 'utf8'))
  const ok = Array.isArray(raw) && raw.every(p => Array.isArray(p) && p.length === 2 && p.every(k => typeof k === 'string'))
  if (!ok) throw new Error(`${path} must hold a JSON array of [duplicate, original] key pairs`)
  return raw as [string, string][]
}

async function main(): Promise<void> {
  const o = parseArgs(process.argv.slice(2))
  const { records, label } = await load(o)
  const pairs = o.pairs === undefined ? [] : readPairs(o.pairs)
  const byKey = new Map(records.map(r => [r.key, r]))
  const names = o.variants.includes('all') ? Object.keys(VARIANTS) : o.variants.length > 0 ? o.variants : ['bm25']

  const json: unknown[] = []
  for (const name of names) {
    const started = Date.now()
    const result = evaluate(VARIANTS[name]!, records, { pairs, sample: o.sample, tasks: o.tasks }, (done, total) => {
      if (done % 250 === 0 || done === total) process.stderr.write(`\r${name}: ${done}/${total} cases`)
    })
    process.stderr.write(`\r${name}: done in ${((Date.now() - started) / 1000).toFixed(1)} s${' '.repeat(20)}\n`)
    if (o.json) {
      json.push({
        variant: name,
        mirror: label,
        rows: result.rows.map(r => ({ label: r.label, ...summarize(r.outcomes.map(x => x.rank), KS) })),
        skipped: result.skipped,
      })
      continue
    }
    console.log(formatReport(name, label, result))
    if (o.slices) console.log(`\n${formatSlices(result)}`)
    if (o.misses > 0) console.log(`\n${formatMisses(result, byKey, o.misses)}`)
    if (pairs.length === 0 && o.tasks.length === 0) {
      const dupes = records.filter(r => r.resolution === 'Duplicate').length
      if (dupes > 0) console.log(`\n${dupes} issues are resolved as Duplicate. Pass --pairs to score the duplicate task.`)
    }
  }
  if (o.json) console.log(JSON.stringify(json.length === 1 ? json[0] : json, null, 2))
}

main().catch(error => {
  console.error(`retrieval-eval: ${error instanceof Error ? error.message : String(error)}`)
  process.exit(2)
})
