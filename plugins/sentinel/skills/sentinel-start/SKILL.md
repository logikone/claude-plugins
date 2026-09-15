---
name: sentinel-start
description: >
  This skill should be used when the user wants this session to watch for
  other Claude Code sessions and announce itself to them — "make this
  session a sentinel", "watch for new sessions and tell them to relay X
  here", "become the go-to session for Y", or "start monitoring for hand-offs".
version: 0.1.0
argument-hint: "[purpose text] [-- scope text]"
allowed-tools: ["Bash", "Read", "Monitor", "TaskStop", "ListAgents", "SendMessage", "AskUserQuestion"]
---

# Sentinel Start

Turn this session into a **sentinel**: it watches for new Claude Code
sessions on this machine, filters out ephemeral subagent noise, and
announces itself to each real new session — stating its purpose and what
should be handed off to it.

> **Deferred tools.** `AskUserQuestion` is deferred-only. Load its schema via
> `ToolSearch` before the first call (e.g.
> `ToolSearch({query: "select:AskUserQuestion"})`). Otherwise the call fails
> with `InputValidationError`.

## Step 0 — Determine purpose and scope

Parse `$ARGUMENTS`. If it has content, treat everything before ` -- ` as the
purpose and everything after as the scope (what specifically should be
handed off — e.g. "logikone/claude-plugins marketplace plugins only"). Skip
to Step 1.

If `$ARGUMENTS` is empty, **infer candidate purposes from this session's own
context** rather than asking a blank question:

- What has this conversation actually been doing (recent messages, files
  touched, commits made)?
- The repo's `CLAUDE.md` (root and any subdirectory ones) — what does it say
  this repo/project is?
- `git remote -v` and current branch — what repo and work-in-progress does
  this point to?

Compose 2-3 concrete, one-line purpose candidates from that (not generic
placeholders — reflect what this session is actually positioned to help
with), plus a scope line for each. Then call `AskUserQuestion` with those as
options (free-text "Other" is automatic) so the user picks or corrects
before anything is registered or broadcast. Do not register a guessed
purpose without this confirmation — it gets sent to other sessions.

## Step 1 — Register in the shared registry

```bash
id=$(uuidgen | tr 'A-Z' 'a-z')
bash "${CLAUDE_PLUGIN_ROOT}/scripts/registry.sh" register "$id" "<short-name>" "<purpose>" "<scope>" "<this-session-ref>"
```

`<this-session-ref>` is this session's own address as other sessions would
name it in `SendMessage` — call `ListAgents` once if you don't already know
it (it's printed as "This session is X").

Save `id` — you need it to deregister later and to `touch` (heartbeat) it
periodically. Write it to `$CLAUDE_JOB_DIR/tmp/sentinel_id` (or, if this
session has no job dir, `.git`-adjacent scratch space) so a resumed
conversation can find it again.

## Step 2 — Announce to every session that already exists

Call `ListAgents`. This is your baseline — but a sentinel exists to be
found, so don't just record these names silently and wait for the *next*
session to show up. For each peer:

- Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/skip-pattern.sh" "<name>"` (pass
  the full `"<name> [<ref>]"` form straight from `ListAgents` — the script
  strips the ref itself). Exit 0 means skip (ephemeral subagent).
- Otherwise `SendMessage` it the same intro described in Step 4 below.

Then write the full current peer list to a state file (e.g.
`$CLAUDE_JOB_DIR/tmp/sentinel_known.json`) — this is your baseline; anyone
on it has now been announced to (or correctly skipped), so future events
only need to act on names *not* in this file.

## Step 3 — Arm the watcher

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/watch-sockets.sh"
```

Arm this with `Monitor` (description: `sentinel <name>: new session sockets`,
`timeout_ms: 1800000`). Each `NEW_SOCKET <file>` line is one event.

## Step 4 — On every Monitor event (including a re-arm after expiry)

1. Call `ListAgents`.
2. For each peer not in your known-sessions state file:
   - Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/skip-pattern.sh" "<name>"`
     (full `"<name> [<ref>]"` form is fine). Exit 0 means skip (ephemeral
     subagent) — do not message it.
   - Otherwise, `SendMessage` it your intro: state the purpose and scope
     from Step 0/1, verbatim — don't paraphrase scope loosely, that's what
     keeps hand-offs on-topic. Example shape: "This session (<name>)
     <purpose>. Scope: <scope>. If you hit something matching that, relay
     it here and I'll act on it."
   - If `SendMessage` reports the name unreachable, re-run `ListAgents` —
     sessions frequently rename themselves mid-flight; match by ref instead.
3. Overwrite the known-sessions state file with the full current peer list
   (do this for skipped names too, so they aren't re-evaluated every cycle).
4. `bash "${CLAUDE_PLUGIN_ROOT}/scripts/registry.sh" touch "$id"` — heartbeat,
   so other sessions' pull-side lookups can tell this sentinel is alive.
5. Re-arm `Monitor` with the same command for another 30 minutes. On an
   expiry event specifically, do one full `ListAgents` reconciliation pass
   first (same as steps 1-4) — it catches misses (e.g. a session whose
   socket got created before this Monitor was armed).

## Notes

- A sentinel only reacts while this conversation is live and processing
  Monitor notifications — it is not an OS-level daemon. If the user ends
  this session, run `/sentinel:sentinel-stop` first so the registry entry
  doesn't linger and mislead the pull-side `SessionStart` hook.
- Multiple sentinels can run at once, each with a different purpose/scope.
  They don't coordinate with each other beyond both being visible in the
  shared registry.
