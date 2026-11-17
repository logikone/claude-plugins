import { afterAll, expect, test } from 'bun:test'
import { Database } from 'bun:sqlite'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { deliver, runSchedule } from '../../plugins/jira-workflow/server/schedules'
import { routine } from '../../plugins/jira-workflow/scripts/codex-routine'

const dir = mkdtempSync(join(tmpdir(), 'jira-schedules-'))
const thread = crypto.randomUUID()
const original = {
  home: process.env.CODEX_HOME,
  thread: process.env.CODEX_THREAD_ID,
  agent: process.env.JW_ROUTINE_AGENT_ID,
}
process.env.CODEX_HOME = dir
process.env.CODEX_THREAD_ID = thread
process.env.JW_ROUTINE_AGENT_ID = 'agt_fixture'
afterAll(() => {
  for (const [key, value] of Object.entries({
    CODEX_HOME: original.home,
    CODEX_THREAD_ID: original.thread,
    JW_ROUTINE_AGENT_ID: original.agent,
  })) {
    if (value === undefined) delete process.env[key]
    else process.env[key] = value
  }
  rmSync(dir, { recursive: true, force: true })
})

test('a durable one-shot queues once when two clients open the same store', async () => {
  const args = {
    action: 'create',
    thread,
    skill: 'standup',
    project: 'PROJ',
    cron: '* * * * *',
    durable: true,
    once: true,
  }
  const job = await runSchedule('session_schedule', args)
  const path = join(dir, 'jira-workflow', 'schedules.sqlite')
  const first = new Database(path),
    second = new Database(path)
  const sent: string[] = []
  const queue = async (job: { id: string }) => {
    await Bun.sleep(5)
    sent.push(job.id)
  }
  try {
    await Promise.all([deliver(first, queue, () => job.due), deliver(second, queue, () => job.due)])
    expect(sent).toEqual([job.id])
    expect(await runSchedule('session_schedule', { action: 'list', thread })).toEqual([])
  } finally {
    first.close()
    second.close()
  }
})

test('a restarted client recovers a reminder claimed before delivery', async () => {
  const job = await runSchedule('session_schedule', {
    action: 'create',
    thread,
    skill: 'standup',
    project: 'PROJ',
    cron: '* * * * *',
    once: true,
    durable: true,
  })
  const db = new Database(join(dir, 'jira-workflow', 'schedules.sqlite'))
  const leaseEnd = job.due + 120_000
  db.query("UPDATE jobs SET claim='stopped-client', claimed_until=? WHERE id=?").run(leaseEnd, job.id)
  const sent: string[] = []
  try {
    const queue = async (row: { id: string }) => {
      sent.push(row.id)
    }
    await deliver(db, queue, () => leaseEnd - 1)
    expect(sent).toEqual([])
    await deliver(db, queue, () => leaseEnd)
    expect(sent).toEqual([job.id])
  } finally {
    db.close()
  }
})

test('a long delivery batch gives each subsequent reminder a fresh lease', async () => {
  const args = {
    action: 'create',
    thread,
    skill: 'standup',
    project: 'PROJ',
    cron: '* * * * *',
    once: true,
    durable: true,
  }
  const jobs = [await runSchedule('session_schedule', args), await runSchedule('session_schedule', args)]
  const db = new Database(join(dir, 'jira-workflow', 'schedules.sqlite'))
  let time = Math.max(...jobs.map((job) => job.due))
  const sent: string[] = []
  try {
    await deliver(
      db,
      async (row) => {
        sent.push(row.id)
        if (sent.length === 1) time += 125_000
        else
          await deliver(
            db,
            async (duplicate) => {
              sent.push(duplicate.id)
            },
            () => time,
          )
      },
      () => time,
    )
    expect(sent.sort()).toEqual(jobs.map((job) => job.id).sort())
  } finally {
    db.close()
  }
})

test('session reminders list and cancel within the same thread', async () => {
  const job = await runSchedule('session_schedule', {
    action: 'create',
    thread,
    skill: 'groom',
    project: 'PROJ',
    cron: '*/10 * * * *',
  })
  expect((await runSchedule('session_schedule', { action: 'list', thread }))[0].durable).toBe(false)
  await expect(
    runSchedule('session_schedule', { action: 'cancel', thread: crypto.randomUUID(), id: job.id }),
  ).rejects.toThrow()
  expect(await runSchedule('session_schedule', { action: 'cancel', thread, id: job.id })).toEqual({
    cancelled: job.id,
  })
})

test('a cloud routine creates a fresh agent session and a manual run uses its invocation endpoint', async () => {
  const calls: any[] = []
  const api = async (method: string, path: string, body?: unknown) => {
    calls.push({ method, path, body })
    return { id: 'auto_fixture', name: 'jira-review' }
  }
  const settings = {
    name: 'jira-review',
    expression: '30 10 * * 1',
    timezone: 'America/Denver',
    prompt: 'Review PROJ',
  }
  await routine('create', settings, api)
  expect(calls[0].body.target).toMatchObject({
    type: 'new_session',
    agent_id: 'agt_fixture',
    input: [{ role: 'user', content: [{ type: 'input_text', text: 'Review PROJ' }] }],
  })
  expect(calls[0].body).toMatchObject({
    type: 'periodic',
    timezone: 'America/Denver',
    expression: settings.expression,
  })
  await routine('run', { id: 'auto_fixture' }, api)
  expect(calls.map((x) => [x.method, x.path])).toEqual([
    ['POST', ''],
    ['GET', '/auto_fixture'],
    ['POST', '/auto_fixture/invocations'],
  ])
})

test("cloud list filters Jira schedules across pages and rejects another application's ID", async () => {
  const calls: string[] = []
  const api = async (method: string, path: string) => {
    calls.push(path)
    if (path === '/auto_other') return { name: 'unrelated' }
    if (path.includes('after=')) return { data: [{ name: 'jira-daily', id: 'auto_jira' }], has_more: false }
    return { data: [{ name: 'other', id: 'auto_other' }], has_more: true }
  }
  expect((await routine('list', {}, api))[0].id).toBe('auto_jira')
  await expect(routine('cancel', { id: 'auto_other' }, api)).rejects.toThrow()
  expect(calls).toEqual(['?limit=100', '?limit=100&after=auto_other', '/auto_other'])
})
