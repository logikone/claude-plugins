import { Database } from 'bun:sqlite'
import { existsSync, mkdirSync } from 'node:fs'
import { homedir } from 'node:os'
import { dirname, isAbsolute, join } from 'node:path'

export const scheduleSpecs = [
  {
    name: 'session_schedule',
    description:
      'Create, list or cancel reminders for a Codex thread. Times are UTC. Read the jira-cron skill before creating a reminder.',
    inputSchema: {
      type: 'object',
      additionalProperties: false,
      required: ['action'],
      properties: {
        action: { type: 'string', enum: ['create', 'list', 'cancel'] },
        thread: { type: 'string' },
        id: { type: 'string' },
        skill: { type: 'string' },
        project: { type: 'string' },
        cron: { type: 'string' },
        once: { type: 'boolean' },
        durable: { type: 'boolean' },
      },
    },
  },
]

const week = 7 * 24 * 60 * 60 * 1000
const idPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
type Job = {
  id: string
  thread: string
  skill: string
  project: string
  cron: string
  once: number
  due: number
  expires: number
  error: string | null
}
let transient: Database | undefined
let persistent: Database | undefined
let ticker: ReturnType<typeof setInterval> | undefined

function database(file: string) {
  const db = new Database(file, { create: true })
  db.exec(`PRAGMA busy_timeout=3000;
    CREATE TABLE IF NOT EXISTS jobs (
      id TEXT PRIMARY KEY, thread TEXT NOT NULL, skill TEXT NOT NULL, project TEXT NOT NULL,
      cron TEXT NOT NULL, once INTEGER NOT NULL, due INTEGER NOT NULL, expires INTEGER NOT NULL, error TEXT,
      claim TEXT, claimed_until INTEGER NOT NULL DEFAULT 0
    )`)
  return db
}

function durableFile() {
  const configured = process.env.CODEX_HOME
  const base = join(
    configured && isAbsolute(configured) ? configured : join(homedir(), '.codex'),
    'jira-workflow',
  )
  return join(base, 'schedules.sqlite')
}

function durable(create: boolean) {
  if (persistent) return persistent
  const file = durableFile()
  if (!create && !existsSync(file)) return undefined
  mkdirSync(dirname(file), { recursive: true, mode: 0o700 })
  persistent = database(file)
  return persistent
}

function nextTime(cron: string, from: number) {
  if (cron.trim().split(/\s+/).length !== 5) throw new Error('Use a five-field UTC cron expression')
  const date = Bun.cron.parse(cron, new Date(from), { tz: 'UTC' })
  if (!date || date.getTime() <= from) throw new Error('Cron has no future occurrence')
  return date.getTime()
}

// Claim each occurrence before queueing. Two Codex clients can open the same durable store.
export async function deliver(db: Database, queue: (job: Job) => Promise<void>, clock = Date.now) {
  const now = clock()
  db.query('DELETE FROM jobs WHERE expires <= ?').run(now)
  const due = db
    .query<
      Job,
      [number, number]
    >('SELECT * FROM jobs WHERE due <= ? AND claimed_until <= ? AND error IS NULL')
    .all(now, now)
  for (const job of due) {
    const claimedAt = clock()
    const claim = crypto.randomUUID()
    const claimed = db
      .query(
        'UPDATE jobs SET claim=?, claimed_until=? WHERE id=? AND due=? AND claimed_until<=? AND expires>? AND error IS NULL',
      )
      .run(claim, claimedAt + 120_000, job.id, job.due, claimedAt, claimedAt)
    if (!claimed.changes) continue
    try {
      await queue(job)
      if (job.once) db.query('DELETE FROM jobs WHERE id=? AND claim=?').run(job.id, claim)
      else
        db.query('UPDATE jobs SET due=?, claim=NULL, claimed_until=0 WHERE id=? AND claim=?').run(
          nextTime(job.cron, clock()),
          job.id,
          claim,
        )
    } catch (error) {
      db.query('UPDATE jobs SET error=?, claim=NULL, claimed_until=0 WHERE id=? AND claim=?').run(
        String(error),
        job.id,
        claim,
      )
    }
  }
}

async function queue(job: Job) {
  const message = `Reminder ${job.id}/${job.due}. Run the installed jira-workflow:jira-${job.skill} skill for project ${job.project}.`
  const proc = Bun.spawn(['codex', 'queue', '--thread', job.thread, '--message', message], {
    timeout: 30_000,
    stdout: 'ignore',
    stderr: 'pipe',
  })
  const diagnostic = await new Response(proc.stderr).text()
  if ((await proc.exited) !== 0) throw new Error(diagnostic.trim() || 'codex queue failed')
}

function watch() {
  if (ticker) return
  ticker = setInterval(() => {
    for (const db of [transient, persistent]) {
      if (db) void deliver(db, queue).catch((e) => console.error('jira-workflow schedule:', e.message))
    }
  }, 10_000)
  ticker.unref()
}

export function startSchedules() {
  try {
    if (durable(false)) watch()
  } catch (error) {
    console.error('Could not restore Jira reminders:', error)
  }
}

export async function runSchedule(name: string, args: Record<string, unknown>) {
  if (name !== 'session_schedule') throw new Error('Unknown schedule operation')
  const thread = String(args.thread ?? '')
  if (!idPattern.test(thread)) throw new Error('Pass the current Codex thread UUID')
  const active = process.env.CODEX_THREAD_ID
  if (active && thread !== active)
    throw new Error('The requested thread differs from the active Codex thread')
  const stores = [transient, durable(false)].filter((db): db is Database => !!db)
  if (args.action === 'list') {
    return stores.flatMap((db) =>
      db
        .query<Job, [string, number]>('SELECT * FROM jobs WHERE thread=? AND expires>? ORDER BY due')
        .all(thread, Date.now())
        .map((job) => ({ ...job, durable: db === persistent })),
    )
  }
  if (args.action === 'cancel') {
    const id = String(args.id ?? '')
    for (const db of stores) {
      if (db.query('DELETE FROM jobs WHERE thread=? AND id=?').run(thread, id).changes)
        return { cancelled: id }
    }
    throw new Error('No matching reminder in this thread')
  }
  if (args.action !== 'create') throw new Error('Unknown schedule action')
  const skill = String(args.skill ?? ''),
    project = String(args.project ?? ''),
    cron = String(args.cron ?? '')
  if (
    !/^[a-z-]+$/.test(skill) ||
    ['cron', 'routine'].includes(skill) ||
    !existsSync(join(import.meta.dir, '..', 'skills', `jira-${skill}`, 'SKILL.md'))
  )
    throw new Error('Unknown Jira workflow skill')
  if (!/^[A-Z][A-Z0-9_]*$/.test(project)) throw new Error('Invalid Jira project key')
  const now = Date.now(),
    due = nextTime(cron, now),
    expires = now + week
  if (due >= expires) throw new Error('The reminder expires before its first run')
  const db = args.durable === true ? durable(true)! : (transient ??= database(':memory:'))
  const id = crypto.randomUUID()
  db.query('INSERT INTO jobs (id,thread,skill,project,cron,once,due,expires) VALUES (?,?,?,?,?,?,?,?)').run(
    id,
    thread,
    skill,
    project,
    cron,
    args.once === true ? 1 : 0,
    due,
    expires,
  )
  watch()
  return { id, thread, due, expires, durable: db === persistent }
}
