import { expect, test } from 'claude-code/testing'
import { configured, issueTypesGet, issueTypesPut, resolveCloudId } from './cache'
import { fakeCtx, fakeProcess, ran, scriptArgv } from './fake-ctx'
import { only } from './connector-world'
import type { Dialect } from './connector-world'
import { ConnectorError, newNet } from './jira'

const TYPES = [
  { id: '10075', name: 'Story', subtask: false, hierarchyLevel: 0 },
  { id: '10000', name: 'Epic', subtask: false, hierarchyLevel: 1 },
]

test('issueTypesGet returns the stored array on a hit', async () => {
  const { process, calls } = fakeProcess(() => ran(JSON.stringify(TYPES)))

  const got = await issueTypesGet(fakeCtx({ process }), 'DEMO', 'c1')

  expect(got).toEqual(TYPES)
  expect(calls).toEqual([scriptArgv('jw-cache.sh', 'issue-types', 'get', 'DEMO', '--json', '--site', 'c1')])
})

test('issueTypesGet returns undefined on a miss, exit 1', async () => {
  const { process } = fakeProcess(() => ran('', 1))

  expect(await issueTypesGet(fakeCtx({ process }), 'DEMO', 'c1')).toBeUndefined()
})

test('issueTypesGet throws on a usage error, exit 2', async () => {
  const { process } = fakeProcess(() => ran('', 2, 'jw-cache: bad usage'))

  await expect(issueTypesGet(fakeCtx({ process }), 'DEMO', 'c1')).rejects.toThrow(/bad usage/)
})

test('issueTypesPut passes the project and the JSON array, and throws on a failure', async () => {
  const ok = fakeProcess(() => ran())
  await issueTypesPut(fakeCtx({ process: ok.process }), 'DEMO', TYPES, 'c1')
  expect(ok.calls).toEqual([scriptArgv('jw-cache.sh', 'issue-types', 'put', 'DEMO', JSON.stringify(TYPES), '--site', 'c1')])

  const bad = fakeProcess(() => ran('', 2, 'jw-cache: issue-types put expects'))
  await expect(issueTypesPut(fakeCtx({ process: bad.process }), 'DEMO', TYPES, 'c1')).rejects.toThrow(/expects/)
})

test('configured is true when the root holds .jira-workflow.json', async () => {
  const { process, calls } = fakeProcess(argv => (argv[0] === 'test' ? ran() : ran('/work\n')))

  const got = await configured(fakeCtx({ process }))

  expect(got).toEqual({ ok: true })
  expect(calls).toEqual([scriptArgv('jw-config.sh', 'root'), ['test', '-f', '/work/.jira-workflow.json']])
})

test('configured is false when the root has no .jira-workflow.json, and names the root', async () => {
  const { process } = fakeProcess(argv => (argv[0] === 'test' ? ran('', 1) : ran('/work\n')))

  expect(await configured(fakeCtx({ process }))).toEqual({ ok: false, root: '/work' })
})

test('configured throws when jw-config.sh cannot name a root', async () => {
  const { process } = fakeProcess(() => ran('', 1, 'jw-config: boom'))

  await expect(configured(fakeCtx({ process }))).rejects.toThrow(/boom/)
})

// resolveCloudId: a fake `$` with a process and an Atlassian connector.
const cloudWorld = (cached: string | undefined, sites: unknown, dialect: Dialect = 'v1') => {
  const { process, calls } = fakeProcess(argv => {
    if (argv[2] === 'cloud-id' && argv[3] === 'get') return cached === undefined ? ran('', 1) : ran(`${cached}\n`)
    if (argv[2] === 'cloud-id' && argv[3] === 'put') return ran()
    return undefined
  })
  const mcpCalls: { tool: string; args: unknown }[] = []
  const ctx = fakeCtx({
    process,
    mcp: {
      call: only(dialect, async (_server: string, tool: string, args: unknown) => {
        mcpCalls.push({ tool, args })
        return { content: [{ type: 'text', text: JSON.stringify(sites) }], isError: false }
      }),
    },
  })
  return { ctx, calls, mcpCalls }
}

test('resolveCloudId prefers the given id and touches nothing', async () => {
  const { ctx, calls, mcpCalls } = cloudWorld('cached-id', [])

  expect(await resolveCloudId(ctx, 'given-id', newNet(10_000))).toBe('given-id')
  expect(calls).toEqual([])
  expect(mcpCalls).toEqual([])
})

test('resolveCloudId then reads the cache', async () => {
  const { ctx, mcpCalls } = cloudWorld('cached-id', [])

  expect(await resolveCloudId(ctx, undefined, newNet(10_000))).toBe('cached-id')
  expect(mcpCalls).toEqual([])
})

test('resolveCloudId then discovers the first site and puts its id', async () => {
  const { ctx, calls, mcpCalls } = cloudWorld(undefined, [{ id: 'site-1', name: 'a' }, { id: 'site-2', name: 'b' }])

  expect(await resolveCloudId(ctx, undefined, newNet(10_000))).toBe('site-1')
  expect(mcpCalls).toEqual([{ tool: 'getAccessibleAtlassianResources', args: {} }])
  expect(calls.at(-1)).toEqual(scriptArgv('jw-cache.sh', 'cloud-id', 'put', 'site-1'))
})

test('resolveCloudId reads the site list of the V2 connector: the first resource, by its cloudId', async () => {
  const { ctx, calls } = cloudWorld(undefined, { data: { resources: [{ cloudId: 'site-9', url: 'https://x.atlassian.net' }] } }, 'v2')

  expect(await resolveCloudId(ctx, undefined, newNet(10_000))).toBe('site-9')
  expect(calls.at(-1)).toEqual(scriptArgv('jw-cache.sh', 'cloud-id', 'put', 'site-9'))
})

test('resolveCloudId throws tool_error when no site is accessible, and puts nothing', async () => {
  const { ctx, calls } = cloudWorld(undefined, [])

  const error = await resolveCloudId(ctx, undefined, newNet(10_000)).then(
    () => undefined,
    (e: unknown) => e,
  )

  expect(error).toBeInstanceOf(ConnectorError)
  expect((error as ConnectorError).reason).toBe('tool_error')
  expect(calls.some(argv => argv.includes('put'))).toBe(false)
})
