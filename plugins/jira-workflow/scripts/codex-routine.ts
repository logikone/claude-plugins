// Runs confirmed jira-routine actions against the OpenAI Agents API.
const endpoint = 'https://api.openai.com/v1/agents/automations'
type Request = (method: string, path: string, body?: unknown) => Promise<any>

async function request(method: string, path: string, body?: unknown) {
  const key = process.env.OPENAI_API_KEY
  if (!key) throw new Error('Set OPENAI_API_KEY for the project that owns the routine agent')
  const reply = await fetch(endpoint + path, {
    method,
    redirect: 'error',
    signal: AbortSignal.timeout(30000),
    headers: {
      Authorization: `Bearer ${key}`,
      'OpenAI-Beta': 'agents=v1',
      'Content-Type': 'application/json',
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  const result = await reply.json()
  if (!reply.ok) throw new Error(`Agents API ${reply.status}: ${result.error?.message ?? 'request failed'}`)
  return result
}

export async function routine(action: string, input: any, call: Request = request) {
  if (action === 'list') {
    const result = []
    let after = ''
    do {
      const page = await call('GET', '?limit=100' + (after ? '&after=' + encodeURIComponent(after) : ''))
      for (const item of page.data) {
        if (item.name?.startsWith('jira-'))
          result.push({
            id: item.id,
            name: item.name,
            status: item.status,
            expression: item.expression,
            timezone: item.timezone,
            run_at: item.run_at,
          })
      }
      if (!page.has_more) break
      const cursor = page.last_id || page.data.at(-1)?.id
      if (!cursor || cursor === after) throw new Error('Agents API returned a non-advancing cursor')
      after = cursor
    } while (after)
    return result
  }
  if (action === 'run' || action === 'cancel') {
    if (!/^auto_[a-zA-Z0-9_-]+$/.test(input.id)) throw new Error('Use the exact automation ID from list')
    const path = '/' + input.id
    const saved = await call('GET', path)
    if (!saved.name?.startsWith('jira-')) throw new Error('This automation is outside jira-workflow')
    return action === 'run' ? call('POST', path + '/invocations') : call('DELETE', path)
  }
  if (action !== 'create') throw new Error('Choose create, list, run or cancel')
  if (!/^jira-[a-z0-9-]+$/.test(input.name) || typeof input.prompt !== 'string' || !input.prompt.trim())
    throw new Error('Supply a jira- name and the confirmed prompt')
  const agent_id = process.env.JW_ROUTINE_AGENT_ID
  if (!agent_id) throw new Error('Set JW_ROUTINE_AGENT_ID to a saved agent with Jira access')
  const schedule =
    input.run_at !== undefined
      ? { type: 'once', run_at: input.run_at }
      : { type: 'periodic', expression: input.expression, timezone: input.timezone }
  if (input.run_at !== undefined) {
    if (input.expression || !Number.isSafeInteger(input.run_at) || input.run_at <= Date.now() / 1000)
      throw new Error('Supply one future Unix timestamp in seconds')
  } else if (
    typeof input.expression !== 'string' ||
    input.expression.trim().split(/\s+/).length !== 5 ||
    typeof input.timezone !== 'string' ||
    !Bun.cron.parse(input.expression, new Date(), { tz: input.timezone })
  ) {
    throw new Error('Supply a five-field cron expression and an IANA timezone')
  }
  return call('POST', '', {
    ...schedule,
    name: input.name,
    target: {
      type: 'new_session',
      agent_id,
      environment: input.environment ?? { type: 'openai_hosted' },
      input: [{ role: 'user', content: [{ type: 'input_text', text: input.prompt }] }],
    },
  })
}

if (import.meta.main) {
  try {
    const action = process.argv[2]
    const input = action === 'list' ? {} : JSON.parse(await Bun.stdin.text())
    const result = await routine(action, input)
    // A create response can contain the saved instructions and environment.
    console.log(
      JSON.stringify(
        action === 'list' ? result : { id: result.id, status: result.status, deleted: result.deleted },
      ),
    )
  } catch (error) {
    console.error(error instanceof Error ? error.message : error)
    process.exitCode = 1
  }
}
