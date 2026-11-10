import type { Ctx } from './script'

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
