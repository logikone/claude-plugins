import { expect, test } from 'claude-code/testing'
import { fakeCtx } from './fake-ctx'
import { runScript } from './script'

type Call = { argv: readonly string[]; init: unknown }

const processFake = (answer: () => { exitCode: number; stdout: string; stderr: string }) => {
  const calls: Call[] = []
  const ctx = fakeCtx({
    process: {
      run: async (argv: readonly string[], init?: unknown) => {
        calls.push({ argv, init })
        return answer()
      },
    },
  })
  return { ctx, calls }
}

test('runScript runs bash on a script of the plugin', async () => {
  const { ctx, calls } = processFake(() => ({ exitCode: 0, stdout: '/repo/.jira-workflow.cache.json\n', stderr: '' }))

  const run = await runScript(ctx, 'jw-cache.sh', ['path'])

  expect(calls.map(c => c.argv)).toEqual([['bash', '/plugin/scripts/jw-cache.sh', 'path']])
  expect(run).toEqual({ exitCode: 0, stdout: '/repo/.jira-workflow.cache.json\n', stderr: '' })
})

test('a non-zero exit code returns and never throws', async () => {
  const { ctx } = processFake(() => ({ exitCode: 3, stdout: '', stderr: 'cursor_repeat' }))

  const run = await runScript(ctx, 'jw-review.sh', ['paginate'])

  expect(run).toEqual({ exitCode: 3, stdout: '', stderr: 'cursor_repeat' })
})

test('a process that cannot start rejects', async () => {
  const ctx = fakeCtx({
    process: {
      run: async () => {
        throw new Error('spawn bash ENOENT')
      },
    },
  })

  await expect(runScript(ctx, 'jw-cache.sh', ['path'])).rejects.toThrow(/ENOENT/)
})

test('a script output that the engine cut at 4 MiB rejects, so it never reads as a smaller result', async () => {
  const ctx = fakeCtx({
    process: {
      run: async () => ({ exitCode: 0, stdout: '{"partial":', stderr: '', isStdoutTruncated: true, isStderrTruncated: false }),
    },
  })

  await expect(runScript(ctx, 'jw-review.sh', ['prepare'])).rejects.toThrow(/4 MiB/)
})

test('init passes cwd, stdin and timeout to the process', async () => {
  const { ctx, calls } = processFake(() => ({ exitCode: 0, stdout: '', stderr: '' }))

  await runScript(ctx, 'jw-cache.sh', ['issue-types', 'put', 'DEMO', '[]'], {
    cwd: '/work',
    stdin: 'x',
    timeoutMs: 5000,
  })

  expect(calls.map(c => c.init)).toEqual([{ cwd: '/work', stdin: 'x', timeoutMs: 5000 }])
})
