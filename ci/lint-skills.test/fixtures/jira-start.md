---
name: jira-start
description: Use when testing the issue brief rules.
allowed-tools: ["mcp__jira-workflow__issue_brief"]
---

If `issue_brief` is missing from the tool list, call `getJiraIssue` with `fields` set.
If the field cache is cold, call `getJiraIssue` once with `fields: ["*all"]`.
If the tool returns an error, do not retry through a raw `getJiraIssue`.
Pass the `Raw:` path to a script. Never read the file into the conversation.
