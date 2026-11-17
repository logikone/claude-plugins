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

Read [host instructions](../../references/hosts.md) before running this workflow.

Posts a comment on a Jira issue. Always drafts the comment first and gets
user approval before writing.

## Invocation

```
/jira-workflow:jira-comment PROJ-1234 "deployed to staging, awaiting verification"
/jira-workflow:jira-comment PROJ-1234
```

If the comment body is omitted, ask the user what to say before drafting.

## Workflow

### Step 1 — Compose Draft

Apply the formatting rules in `$JW_ROOT/references/conventions.md`.
Use plain prose with markdown-style structure: `-` bullets, `**bold**`,
`[text](url)` links, and fenced code blocks. Do not use ATX headings (`#`,
`##`), pipe tables, or raw HTML. The Atlassian MCP renders only this subset
correctly.

**Drafting rules**

- Keep the comment under ~400 characters. Treat 500 as a hard limit. Move
  essential detail into short bullets instead of long sentences.
- Write only the user's intent. Never add a commitment the user did not make.
  Do not write "I'll do X" unless the user said "I'll do X". Avoid: "Reaching
  out to SRE", "I'll sync with the team", "Will post an update Friday",
  "Following up with QA". These commit the user to actions they may not have
  agreed to. If a next step seems obvious, leave it out. The user can add it in
  Step 2. Report current state instead (e.g. "No ETA on the cluster yet").
  A hedged proposal that binds no one ("may be worth checking pool behavior
  at sustained load") is fine. A promise in the user's voice is not.
- Ground every concrete claim (numbers, dates, links, blocker keys) in
  context the user gave or the issue itself. Do not invent metrics or dates.
- Use a professional teammate tone. For bad news, state the facts and
  propose a next step. For a blocker, name the dependency (e.g. `SRE-450`)
  without blame.
- Reference linked artifacts when relevant: a PR (`#892`,
  `https://github.com/.../pull/892`) or a blocker key (`SRE-450`). Do not
  repeat the host issue's own key in the body.
- Never write `TODO`, `TBD`, `<fill>`, `XXX`, or a bracketed placeholder. If
  you lack a value, ask the user before drafting.

Format raw user text with the same rules. Give structured input (steps,
lists) matching markdown structure.

### Step 2 — Display Draft

Show the formatted comment and ask:
```
"Post this comment to PROJ-1234?"

○  Post it
○  Edit first
○  Cancel
```

### Step 3 — Write

Call `addOrEditJiraIssueComment` (V1: `addCommentToJiraIssue`; V2 detail in `$JW_ROOT/references/atlassian-connector.md`) with the confirmed
comment body.

Print: "✓ Comment posted to PROJ-1234."

## Reference Files

- **`$JW_ROOT/references/conventions.md`** — Jira formatting
  rules
