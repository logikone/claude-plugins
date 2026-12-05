import type { Register } from 'claude-code'
import { BRIEF_SPEC, issueBriefTool } from './lib/brief'
import { CHAIN_CONTEXT_SPEC, chainContextTool } from './lib/chain'
import { installGuard } from './lib/guard'
import { ISSUE_TYPES_SPEC, issueTypesTool } from './lib/issue-types'
import { PARENT_CANDIDATES_SPEC, parentCandidatesTool } from './lib/parents'
import { REVIEW_FETCH_SPEC, reviewFetchTool } from './lib/review-fetch'
import { SIMILAR_SPEC, similarIssuesTool } from './lib/similar'
import { SUPERSEDED_SPEC, supersededScanTool } from './lib/superseded'
import { registerTools, serve } from './lib/tools'

export const register: Register = on => {
  installGuard(on)

  on('session.start', async ($, e, next) => {
    await registerTools($, [ISSUE_TYPES_SPEC, REVIEW_FETCH_SPEC, SIMILAR_SPEC, PARENT_CANDIDATES_SPEC, CHAIN_CONTEXT_SPEC, SUPERSEDED_SPEC, BRIEF_SPEC])
    return next(e)
  })

  on('tool.call', { tool: 'mcp__jira-workflow__issue_types' }, ($, e) =>
    serve($, net => issueTypesTool($, e as unknown as Record<string, unknown>, net)),
  )

  on('tool.call', { tool: 'mcp__jira-workflow__review_fetch' }, ($, e) =>
    serve($, net => reviewFetchTool($, e as unknown as Record<string, unknown>, net)),
  )

  on('tool.call', { tool: 'mcp__jira-workflow__similar_issues' }, ($, e) =>
    serve($, net => similarIssuesTool($, e as unknown as Record<string, unknown>, net)),
  )

  on('tool.call', { tool: 'mcp__jira-workflow__parent_candidates' }, ($, e) =>
    serve($, net => parentCandidatesTool($, e as unknown as Record<string, unknown>, net)),
  )

  on('tool.call', { tool: 'mcp__jira-workflow__chain_context' }, ($, e) =>
    serve($, net => chainContextTool($, e as unknown as Record<string, unknown>, net)),
  )

  on('tool.call', { tool: 'mcp__jira-workflow__superseded_scan' }, ($, e) =>
    serve($, net => supersededScanTool($, e as unknown as Record<string, unknown>, net)),
  )

  on('tool.call', { tool: 'mcp__jira-workflow__issue_brief' }, ($, e) =>
    serve($, net => issueBriefTool($, e as unknown as Record<string, unknown>, net)),
  )
}
