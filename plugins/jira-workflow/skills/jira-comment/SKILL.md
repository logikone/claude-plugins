---
name: jira-comment
description: >
  This skill should be used when the user asks to "add a comment to PROJ-XXXX",
  "post a note on this ticket", "comment on this Jira issue", "leave a note
  for the team on PROJ-XXXX", "write a Jira comment", or "add an ad-hoc
  comment without changing status".
version: 0.1.0
argument-hint: "[PROJ-KEY] [comment text]"
allowed-tools: ["Read"]
---

# Jira Post Comment

Posts a comment on a Jira issue. Always drafts the comment for review
before writing.

## Invocation

```
/jira-workflow:jira-comment PROJ-1234 "deployed to staging, awaiting verification"
/jira-workflow:jira-comment PROJ-1234
```

If the comment body is omitted, ask the user what they want to say before
drafting.

## Workflow

### Step 1 — Compose Draft

Apply Jira formatting rules from
`$CLAUDE_PLUGIN_ROOT/references/conventions.md`. Use plain prose with
markdown-style structure (`-` bullets, `**bold**`, `[text](url)` links,
fenced code blocks). The Atlassian MCP renders this correctly in Jira.

If the user provided raw text, format it appropriately. If the user provided
structured content (steps, lists), apply the correct markdown structure.

### Step 2 — Display Draft

Show the formatted comment and ask:
```
"Post this comment to PROJ-1234?"

○  Post it
○  Edit first
○  Cancel
```

### Step 3 — Write

Call `mcp__claude_ai_Atlassian__addCommentToJiraIssue` with the confirmed
comment body.

Print: "✓ Comment posted to PROJ-1234."

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — Jira formatting
  rules
