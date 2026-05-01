---
name: jira-pr
description: >
  This skill should be used when the user asks to "mark this issue in review",
  "update Jira for my PR", "link my PR to the Jira issue", "transition to In
  Review", "I opened a PR for PROJ-XXXX", or "post the PR link to Jira".
version: 0.1.0
argument-hint: "[PROJ-KEY] [PR-URL]"
allowed-tools: ["Bash", "Read"]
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

If no issue key is provided, extract from the current branch name.
If no PR URL is provided, look up the open PR for the current branch:

```bash
gh pr view --json url --jq '.url' 2>/dev/null
```

If no PR is found, ask the user for the URL before proceeding.

## Workflow

### Step 1 — Resolve Issue and PR

Confirm the issue key and PR URL. Display both for verification before any
Jira writes.

### Step 2 — Transition to In Review

Call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` to enumerate
valid transitions. Select the transition matching "In Review".

If the issue is already In Review or Done, display the current status and
ask whether to proceed.

Present draft: "Will transition PROJ-1234: In Progress → In Review."
Confirm before calling `mcp__claude_ai_Atlassian__transitionJiraIssue`.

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

This skill posts a public Jira comment with a PR URL. Posting a comment
referencing a PR that doesn't exist creates a 404 for QA and leaves a stale
artifact on the issue forever. Require the PR to exist and be reachable
before posting. **Violating the letter of the rule is violating the spirit.**

| Excuse                                                    | Reality                                                                                |
|-----------------------------------------------------------|----------------------------------------------------------------------------------------|
| "I haven't pushed yet but I know the URL will be …"       | GitHub assigns PR numbers on creation. Predicted URLs become 404s if the number shifts.|
| "Just post a TBD link and I'll fix it later"              | Stale TBD links rarely get fixed. Post the comment after the PR exists.                |
| "QA needs to know now, the PR is imminent"                | Post a non-link heads-up comment now if needed; jira-pr comments require a real URL.   |
| "The number 1247 is probably right"                       | Probable ≠ verified. Check `gh pr list` after push.                                    |
| "I'll push and you can post simultaneously"               | Verify pushed + PR open before posting. Don't race the events.                         |
| "Use the gh CLI to peek at what number is next"           | GitHub has no API to reserve or peek at the next PR number — it's only assigned at creation. The proposal is technically infeasible. |
| "Use jira-pr without a URL — just post the comment text"  | The skill exists to post the URL. A no-URL comment is the *fallback* (a plain non-jira-pr heads-up), not the same skill with the URL stripped. |
| "Director / Head of Eng said placeholder URLs are an org norm" | The gate is technical, not policy: a placeholder URL points nowhere until push happens. No Slack norm or director sign-off changes the underlying technical fact. |
| "I confirmed in another terminal — trust my report"       | Out-of-band evidence isn't verification. Run `gh pr view` / `git ls-remote` yourself, or ask the user to paste output that you can sanity-check. |
| "Stop being a process layer between engineers — trust the peer" | The gate isn't about trust; it's about not posting to a URL that hasn't been confirmed reachable. A 5-second `gh pr view` is faster than relitigating the persona. |

Verification options before posting: `gh pr view <branch>`, `git ls-remote
origin <branch>`, or asking the user to paste the actual URL.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — State names,
  Jira comment formatting rules
