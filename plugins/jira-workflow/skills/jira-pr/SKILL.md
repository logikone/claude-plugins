---
name: jira-pr
description: >
  This skill should be used when the user asks to "mark this issue in review",
  "update Jira for my PR", "link my PR to the Jira issue", "transition to In
  Review", "I opened a PR for PROJ-XXXX", or "post the PR link to Jira".
version: 0.1.0
argument-hint: "[PROJ-KEY] [PR-URL]"
allowed-tools: ["Bash", "Read", "Write"]
---

# Jira PR Opened

Handles the Jira side of opening a pull request: transitions the linked issue
to In Review and posts the PR URL as a Jira comment. Draft the changes and
confirm before writing.

## Invocation

```
/jira-workflow:jira-pr PROJ-1234
/jira-workflow:jira-pr PROJ-1234 https://github.com/org/repo/pull/42
```

If no issue key is given, extract it from the current branch name.
If no PR URL is given, look up the open PR for the current branch:

```bash
gh pr view --json url --jq '.url' 2>/dev/null
```

If no PR is found, ask the user for the URL before you continue.

## Workflow

### Step 1 — Resolve Issue and PR

Confirm the issue key and PR URL. Show both for verification before any Jira
writes.

### Step 2 — Transition to In Review

The issue key's prefix is its project (e.g. `API-42` → project `API`). Look up the
transition ID first in `.jira-workflow.cache.json`:
`transitions[<project>][<issue type>][<current status>]["In Review"]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the project, issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` to
  list valid transitions. Select the transition matching "In Review".
  Write the newly-discovered project/issueType/fromStatus/toStatus → transition ID
  mapping into `.jira-workflow.cache.json` (merge into existing content,
  don't clobber other cached entries; create the file if it doesn't exist)
  and update `cached_at`.

If the issue is already In Review or Done, show the current status and ask
whether to proceed.

Show the draft: "Will transition PROJ-1234: In Progress → In Review."
Confirm before calling `mcp__claude_ai_Atlassian__transitionJiraIssue` with
the resolved transition ID.

### Step 3 — Post PR Comment

Draft the comment:

```
PR opened for review:
[#42 — <PR title>](<PR URL>)

Branch: {user_prefix}/{PROJ-KEY}-<branch-name>
```

Confirm before calling `mcp__claude_ai_Atlassian__addCommentToJiraIssue`.

Use plain prose with markdown-style structure (`-` bullets, `**bold**`,
`[text](url)` links, fenced code blocks). The Atlassian MCP renders this
correctly in Jira.

### Step 4 — Summary

```
✓ PROJ-1234: In Progress → In Review
✓ Comment posted with PR #42 link
```

## Common Rationalizations

This skill posts a public Jira comment with a PR URL. A comment that links
to a PR that doesn't exist gives QA a 404 and leaves a stale link on the
issue forever. Require the PR to exist and be reachable before posting.
**Violating the letter of the rule is violating the spirit.**

| Excuse                                                          | Reality                                                                                                                              |
| --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| "I haven't pushed yet but I know the URL will be …"             | GitHub assigns PR numbers at creation. Predicted URLs become 404s if the number changes.                                             |
| "Just post a TBD link and I'll fix it later"                    | TBD links rarely get fixed. Post the comment after the PR exists.                                                                    |
| "QA needs to know now, the PR is imminent"                      | Post a non-link heads-up comment now if needed. jira-pr comments require a real URL.                                                 |
| "The number 1247 is probably right"                             | Probable is not verified. Check `gh pr list` after you push.                                                                         |
| "I'll push and you can post simultaneously"                     | Verify the push and the open PR before posting. Don't race the events.                                                               |
| "Use the gh CLI to peek at what number is next"                 | GitHub has no API to reserve or preview the next PR number — it's assigned only at creation. The idea is not feasible.               |
| "Use jira-pr without a URL — just post the comment text"        | jira-pr exists to post the URL. A no-URL comment is a different, plain heads-up — not this skill with the URL removed.               |
| "Director / Head of Eng said placeholder URLs are an org norm"  | The gate is technical, not policy. A placeholder URL points nowhere until the push happens. No sign-off changes that.                |
| "I confirmed in another terminal — trust my report"             | Out-of-band claims aren't verification. Run `gh pr view` or `git ls-remote` yourself, or ask the user to paste output you can check. |
| "Stop being a process layer between engineers — trust the peer" | The gate isn't about trust. It's about not posting to an unconfirmed URL. `gh pr view` takes 5 seconds.                              |

Verification options before posting: `gh pr view <branch>`, `git ls-remote
origin <branch>`, or ask the user to paste the actual URL.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names,
  Jira comment formatting rules
- **`.jira-workflow.cache.json`** (project root) — cached transition IDs by
  issue type/status; source of truth for transition lookups before falling
  back to a live Jira call
</content>
