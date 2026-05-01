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
markdown-style structure: `-` bullets, `**bold**`, `[text](url)` links, and
fenced code blocks. **Do not** use ATX headings (`#`, `##`), pipe tables, or
raw HTML — the Atlassian MCP renders the supported subset correctly; other
markdown does not survive cleanly.

**Drafting principles**

- **Be concise.** Aim under ~400 characters; treat 500 as a hard ceiling. If
  detail is essential, lift it into short bullets rather than long sentences.
- **Stay on the user's intent. Never author commitments in their name.** If
  the user did not say "I'll do X," do not write "I'll do X" in the comment.
  Common slips to avoid: "Reaching out to SRE", "I'll sync with the team", "Will
  post an update Friday", "Following up with QA". These are commitments the
  comment author is making on the user's behalf — they belong to the user, not
  to you. If a next step seems obvious, leave it out and let the user add it
  during review (Step 2). Acceptable: report current state and leave the next
  move to the human (e.g. "No ETA on the cluster yet" — full stop). Hedged
  *proposals* that don't bind anyone ("may be worth checking pool behavior at
  sustained load") are fine; promises in the user's voice are not.
- **Ground every concrete claim** (numbers, dates, links, blocker keys) in
  context the user supplied or the issue itself. Don't fabricate metrics or
  timelines.
- **Tone:** professional teammate update. For bad-news comments, frame
  factually and propose a next step. For blocker comments, name the dependency
  (e.g. `SRE-450`) and avoid finger-pointing or frustration.
- **Reference linked artifacts when relevant.** If a PR or blocker key is in
  play, surface it (`#892`, `https://github.com/.../pull/892`, `SRE-450`). The
  comment lives on its own issue — no need to repeat the host issue's key in
  the body.
- **No untyped placeholders.** Never emit `TODO`, `TBD`, `<fill>`, `XXX`, or
  bracketed slots. If you genuinely lack a value, ask the user before drafting.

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
