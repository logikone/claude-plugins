import type { Ctx, Run } from './script'

/**
 * A plain-object `$` for unit tests of the lib modules. A test passes only the
 * nouns it fakes. Any other noun throws when the module touches it, so a module
 * never reaches a call that its test did not plan for.
 */
export const fakeCtx = (parts: Record<string, unknown> = {}): Ctx => {
  const nouns: Record<string, unknown> = { plugin: { name: 'jira-workflow', root: '/plugin' }, ...parts }
  return new Proxy(nouns, {
    get: (target, key) => {
      if (typeof key === 'symbol' || key in target) return target[key as string]
      throw new Error(`unexpected use of $.${key}`)
    },
  }) as unknown as Ctx
}

/** What a script prints, as a `Run`. */
export const ran = (stdout = '', exitCode = 0, stderr = ''): Run => ({ exitCode, stdout, stderr })

/** The argv of a plugin script call, as `runScript` builds it under `fakeCtx`. */
export const scriptArgv = (name: string, ...args: string[]): string[] => ['bash', `/plugin/scripts/${name}`, ...args]

/**
 * A `process` noun for `fakeCtx`. `answer` gets each argv. A call that it does not
 * answer throws, which fails the test at the call that nobody planned.
 */
export const fakeProcess = (
  answer: (argv: readonly string[], init?: { cwd?: string; stdin?: string; timeoutMs?: number }) => Run | undefined,
) => {
  const calls: (readonly string[])[] = []
  const process = {
    run: async (argv: readonly string[], init?: { cwd?: string; stdin?: string; timeoutMs?: number }) => {
      calls.push(argv)
      const reply = answer(argv, init)
      if (reply === undefined) throw new Error(`unexpected process call: ${argv.join(' ')}`)
      return reply
    },
  }
  return { process, calls }
}
