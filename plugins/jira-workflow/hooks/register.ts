import type { Register } from 'claude-code'
import { ISSUE_TYPES_SPEC, issueTypesTool } from './lib/issue-types'
import { registerTools, serve } from './lib/tools'

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await registerTools($, [ISSUE_TYPES_SPEC])
    return next(e)
  })

  on('tool.call', { tool: 'mcp__jira-workflow__issue_types' }, ($, e) =>
    serve($, net => issueTypesTool($, e as unknown as Record<string, unknown>, net)),
  )
}
