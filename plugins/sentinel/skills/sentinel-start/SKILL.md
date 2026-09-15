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

- What has this conversation been doing (recent messages, files touched,
  commits made)?
- The repo's `CLAUDE.md` (root and any subdirectory ones) — what does it say
  this repo/project is?
- `git remote -v` and current branch — what repo and work-in-progress does
  this point to?

Compose 2-3 concrete, one-line purpose candidates from that (not generic
placeholders — reflect what this session is positioned to help with), plus
a scope line for each. Then call `AskUserQuestion` with those as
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

Save `id` — you need it to deregister later, to `touch` (heartbeat) it
periodically, and to render announcements with `compose-intro.sh`. Write
it to `$CLAUDE_JOB_DIR/tmp/sentinel_id` (or, if this session has no job
dir, `.git`-adjacent scratch space) so a resumed conversation finds it
again. Also pick a path for the known-sessions baseline (e.g.
`$CLAUDE_JOB_DIR/tmp/sentinel_known.json`) — `sentinel-cycle.sh` creates
it empty on first use.

## Step 2 — Announce to every session that already exists

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/sentinel-cycle.sh" "$known_file" "$id"
```

This lists every current session (via `claude agents --json`, excluding
this one), classifies each against the known-sessions file, and — since
the file starts empty — reports everything as new. It has already filtered
ephemeral sessions (claude-mem's `observer-sessions` housekeeping, and the
name-pattern fallback) into `new_skipped`, and written the full current
session-id list back to the known-sessions file, so nothing needs manual
bookkeeping here.

For each entry in `new_real`, `SendMessage` its `session_ref`-equivalent —
use its `name` field as the `to` value — with the output of:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/compose-intro.sh" "$id"
```

Do not wait for the *next* session to show up before announcing — a
sentinel exists to be found.

## Step 3 — Arm the watcher

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/watch-real-sessions.sh"
```

Arm this with `Monitor` (description: `sentinel <name>: new sessions`,
`timeout_ms: 1800000`). Unlike the raw socket stream, this already resolves
each new socket to a session and drops ephemeral ones before they become
an event — each line is the full JSON of one real new session, ready to
message without a follow-up `ListAgents` call.

## Step 4 — On every Monitor event (including a re-arm after expiry)

1. The event line is a session's JSON (`name`, `sessionId`, `cwd`, ...).
   `SendMessage` its `name` with `bash "${CLAUDE_PLUGIN_ROOT}/scripts/compose-intro.sh" "$id"`.
   - If `SendMessage` reports the name unreachable, call `ListAgents` and
     match by ref instead — sessions occasionally rename themselves
     mid-flight, faster than the event reached you.
2. Re-arm `Monitor` with the same command for another 30 minutes. On an
   expiry event specifically, run `sentinel-cycle.sh "$known_file" "$id"`
   once first (same handling as Step 2 for anything in its `new_real`) —
   it catches misses `watch-real-sessions.sh` couldn't (e.g. a session
   whose socket appeared before this Monitor was armed). This also
   touches the registry heartbeat even on a cycle with nothing new.

`watch-real-sessions.sh` already heartbeats implicitly by staying alive,
but the registry only updates `last_seen` when `sentinel-cycle.sh` runs —
so if 30 minutes passes with zero new sessions, the heartbeat still
happens at the Step 4.2 expiry check.

## Notes

- A sentinel only reacts while this conversation is live and processing
  Monitor notifications — it is not an OS-level daemon. If the user ends
  this session, run `/sentinel:sentinel-stop` first so the registry entry
  doesn't linger and mislead the pull-side `SessionStart` hook.
- Multiple sentinels can run at once, each with a different purpose/scope.
  They don't coordinate with each other beyond both being visible in the
  shared registry.
