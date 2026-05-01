# Cross-layer findings to address in Layer 5 (E2E sandbox)

Observations surfaced during other layers that belong to E2E coverage,
not the layer that found them. Recorded so they don't get lost.

## jira-standup data-fetch coverage gap

**Found by**: jira-standup-agent during Layer 4 output-quality work, 2026-05-01.

The `jira-standup` SKILL.md Step 3 reasons over blockers found in both
issuelinks and issue comments. But Step 1-2's JQL fetch
(`searchJiraIssuesUsingJql`) doesn't include `comments` or `issuelinks`
fields by default — those have to be requested explicitly.

Layer 4 verified the skill *reasons correctly given the data*, because
fixtures provided comments and issuelinks inline. In production, the data
fetch would silently omit them, and the skill would never see comment-only
blockers — defeating the entire failure mode the SKILL.md is designed to
prevent.

**Layer 5 must verify**: the actual JQL/MCP call sequence pulls comments
and issuelinks fields, OR the skill body is updated to add a follow-up
fetch when needed.
