---
name: jira-start
description: Use when testing the issue brief rules.
allowed-tools: ["ToolSearch", "mcp__jira-workflow__issue_brief"]
---

In Claude Code, load the deferred tools with one `ToolSearch` call before the first Jira call.
ToolSearch({query: "select:mcp__jira-workflow__issue_brief,mcp__claude_ai_Atlassian_MCP__getJiraIssue"})
Read the cloud ID with `bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get`.
If `issue_brief` is still missing after the ToolSearch load, call `getJiraIssue` with `fields` set.
If the field cache is cold, call `getJiraIssue` once with `fields: ["*all"]`.
If the tool returns an error, do not retry through a raw `getJiraIssue`.
Pass the `Raw:` path to a script. Never read the file into the conversation.
