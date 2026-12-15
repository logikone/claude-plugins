---
name: jira-pr
description: >
  This skill should be used when the user asks to "mark this issue in review",
  "update Jira for my PR", "link my PR to the Jira issue", "transition to In
  Review", "I opened a PR for PROJ-XXXX", or "post the PR link to Jira".
version: 0.1.0
argument-hint: "[PROJ-KEY] [PR-URL]"
allowed-tools: ["Bash", "Read", "Write", "Monitor", "Skill", "ToolSearch"]
---

# Jira PR Opened

Read [host instructions](../../references/hosts.md) before running this workflow.

This skill handles the Jira side of opening a pull request. It moves the
linked issue to the project's review state when the project has one, and it
posts the PR URL as a Jira comment. Draft the changes and confirm before you
write.

## Invocation

```
/jira-workflow:jira-pr PROJ-1234
/jira-workflow:jira-pr PROJ-1234 https://github.com/org/repo/pull/42
```

If the user gave no issue key, extract it from the current branch name.
If the user gave no PR URL, look up the open PR for the current branch:

```bash
gh pr view --json url --jq '.url' 2>/dev/null
```

If you find no PR, ask the user for the URL before you continue.

## Workflow

### Step 0 — Load the Tools and the Cloud ID

In Claude Code, load the tools before the first Jira call. Send this `ToolSearch` call and the
cloud ID read in one message. See "Before the first Jira call" in
`$JW_ROOT/references/atlassian-connector.md` for the V1 names and a cache miss.

```text
ToolSearch({query: "select:mcp__claude_ai_Atlassian_MCP__transitionJiraIssue,mcp__claude_ai_Atlassian_MCP__addOrEditJiraIssueComment,mcp__claude_ai_Atlassian_MCP__executeRead,mcp__claude_ai_Atlassian_MCP__getAccessibleAtlassianResources,Monitor"})
```

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get
```

Pass the printed ID as `cloudId` on every Jira call.

### Step 1 — Resolve Issue and PR

Confirm the issue key and the PR URL. Show both for verification before any
Jira write.

### Step 2 — Transition to the Review State (if the project has one)

Not every workflow has a review state. Resolve the target from the project's
own transitions rather than assuming a name.

Try the cache first. Use the review state's name if a previous run recorded
one. The usual name is "In Review". A project may call it "Code Review" or
"Peer Review", or have no review state. Run:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" transition get <project> <issue type> <current status> "<review status>"
```

- **Exit 0:** use the printed transition ID. Skip
  `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`; V2 detail in `$JW_ROOT/references/atlassian-connector.md`) entirely.
- **Exit 1:** cache miss. A miss does not show whether the state exists.
  Call `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`) to list the
  valid transitions. Pick the transition whose target status means "under
  review": an In Progress–category status that names review, or the workflow's
  documented post-development state. Record it under the name Jira reports:

  ```bash
  bash "${JW_ROOT}/scripts/jw-cache.sh" transition put <project> <issue type> <current status> "<review status>" <id>
  ```

- **No review state in the live list:** the project goes straight from
  development to Done (for example `In Progress → Done`, with no review
  status). Skip the transition entirely. Tell the user in one line: "PROJ has
  no review state; leaving PROJ-1234 In Progress". Then continue to Step 3.
  The PR comment carries the information. Do not substitute another status to
  have something to transition to.

If the issue is in the review state or in a Done-category status, show the
current status and ask whether to proceed.

Show the draft: "Will transition PROJ-1234: In Progress → In Review."
Confirm before you call `transitionJiraIssue` with
the resolved transition ID as a string in `transitionId`. Only V1 takes `transition: {"id": ...}`.
Take the new status from the reply. Do not read the issue again.

If the transition reports `hasScreen: true`, or the write fails with
`Field ... is required`, follow the required-field procedure in
`$JW_ROOT/references/conventions.md` ("Transitions That Require
Fields"). Fetch the transition's fields with `expand: "transitions.fields"`.
Prompt for the allowed values. Retry the same transition id with a `fields`
payload.

### Step 3 — Post PR Comment

Draft the comment:

```
PR opened for review:
[#42 — <PR title>](<PR URL>)

Branch: {user_prefix}/{PROJ-KEY}-<branch-name>
```

Confirm before you call `addOrEditJiraIssueComment` (V1: `addCommentToJiraIssue`).

Use plain prose with markdown-style structure (`-` bullets, `**bold**`,
`[text](url)` links, fenced code blocks). The Atlassian MCP renders this
correctly in Jira.

### Step 4 — Watch the PR and Run Review Rounds

Opening the PR starts the review. Do not stop at the Jira comment. A review
that never gets a re-request shows no error, because no call was made.

1. Start the PR watcher under `Monitor`. Step 0 loaded `Monitor`. Read the watcher path from the
   `watch_script` setting, as `jira-start --through merge` does. When the
   setting is empty, use `~/.claude/scripts/watch-pr.sh`:

   ```bash
   watch_script=$(bash "${JW_ROOT}/scripts/jw-config.sh" get watch_script)
   "${watch_script:-$HOME/.claude/scripts/watch-pr.sh}" <pr-number> <owner/repo>
   ```

2. When the watcher prints `ACTION:`, `NEW REVIEW COMMENT`, `NEW REVIEW BODY`,
   `NEW PR COMMENT`, or `REVIEW: CHANGES_REQUESTED`, run the `review-round`
   skill for that PR. Do not wait for the user to ask.
3. After you push any commit to a PR that Copilot has reviewed, re-request
   Copilot:

   ```bash
   bash ~/.claude/scripts/review-round.sh <pr-number> rerequest
   ```

   Copilot reviews the commit that is head at the time of the request. A push
   after the request stays unreviewed until the next request.
4. The watcher script, the review-round script, and the `review-round` skill
   are part of the user's own setup in `~/.claude`. This plugin does not ship
   them. When one is missing, say so in the summary and tell the user. Never
   skip review handling without saying so.

### Step 5 — Summary

```
✓ PROJ-1234: In Progress → In Review   (omit this line if the project has
                                        no review state)
✓ Comment posted with PR #42 link
✓ PR watcher running; review rounds run on each ACTION line
```

## Common Rationalizations

This skill posts a public Jira comment with a PR URL. A comment that links
to a PR that does not exist gives QA a 404 and leaves a stale link on the
issue forever. Require the PR to exist and to be reachable before you post.
**Violating the letter of the rule is violating the spirit.**

| Excuse                                                          | Reality                                                                                                                              |
| --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| "I haven't pushed yet but I know the URL will be …"             | GitHub assigns PR numbers at creation. Predicted URLs become 404s if the number changes.                                             |
| "Just post a TBD link and I'll fix it later"                    | TBD links rarely get fixed. Post the comment after the PR exists.                                                                    |
| "QA needs to know now, the PR is imminent"                      | Post a non-link heads-up comment now if needed. jira-pr comments require a real URL.                                                 |
| "The number 1247 is probably right"                             | Probable is not verified. Check `gh pr list` after you push.                                                                         |
| "I'll push and you can post simultaneously"                     | Verify the push and the open PR before posting. Do not race the events.                                                              |
| "Use the gh CLI to peek at what number is next"                 | GitHub has no API to reserve or preview the next PR number. It assigns the number only at creation. The idea is not feasible.        |
| "Use jira-pr without a URL — just post the comment text"        | jira-pr exists to post the URL. A no-URL comment is a different, plain heads-up. It is not this skill with the URL removed.          |
| "Director / Head of Eng said placeholder URLs are an org norm"  | The gate is technical, not policy. A placeholder URL points nowhere until the push happens. No sign-off changes that.                |
| "I confirmed in another terminal — trust my report"             | Out-of-band claims are not verification. Run `gh pr view` or `git ls-remote` yourself or ask the user to paste output you can check. |
| "Stop being a process layer between engineers — trust the peer" | The gate is not about trust. It is about not posting to an unconfirmed URL. `gh pr view` takes 5 seconds.                            |

Verify before you post with `gh pr view <branch>` or `git ls-remote
origin <branch>`. You can also ask the user to paste the actual URL.

## Reference Files

- **`$JW_ROOT/references/conventions.md`** — State names,
  Jira comment formatting rules
- **`$JW_ROOT/references/helper-scripts.md`** — `jw-cache.sh`
  contract for transition lookups and write-back
- **`.jira-workflow.cache.json`** (project root) — cached transition IDs by
  project/issue type/status; source of truth for transition lookups before
  falling back to a live Jira call
