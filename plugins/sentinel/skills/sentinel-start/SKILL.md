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

## Step 0 — Check for a resumable sentinel

Derive a candidate short-name from this session's context — the
repository or directory name is usually right (e.g. `claude-plugins` ->
`plugins`, `~/.claude` -> `dotclaude`). This name is the registry lookup
key, independent of exactly how the purpose gets worded.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/registry.sh" get-by-name "<candidate-name>"
```

If this returns an entry, a sentinel with this name exists already —
maybe from a session that ended without `/sentinel:sentinel-stop`. Call
`AskUserQuestion`: resume it (keep its purpose, scope, and id — this
session takes over) or start fresh under a different name. Recommend
resume when `last_seen` is recent; still offer it when stale, but say so.

If the user resumes, get this session's own ref (`ListAgents`, printed as
"This session is X"), then:

```bash
result=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/registry.sh" update "<id>" --session-ref "<this-session-ref>")
id=$(jq -r '.entry.id' <<< "$result")
purpose=$(jq -r '.entry.purpose' <<< "$result")
scope=$(jq -r '.entry.scope' <<< "$result")
```

Save `id`, `purpose`, and `scope` as in Step 2 below, then skip straight to
Step 3 — resuming reuses the existing purpose and scope outright, no
re-discovery needed. (`reannounce` is `true` here as a side effect of the
`session_ref` change; Step 3's announce-to-everyone-existing covers it, so
nothing extra follows from that flag in this path.)

If no entry exists, or the user chooses to start fresh, continue below.

## Step 1 — Determine purpose and scope

Parse `$ARGUMENTS`. If it has content, treat everything before ` -- ` as the
purpose and everything after as the scope (what specifically should be
handed off — e.g. "logikone/claude-plugins marketplace plugins only"). Skip
to Step 2.

If `$ARGUMENTS` is empty, **infer candidate purposes from this session's own
context** rather than asking a blank question:

- What has this conversation been doing (recent messages, files touched,
  commits made)?
- The repo's `CLAUDE.md` or `AGENTS.md` (root and any subdirectory ones) — what does it say
  this repo/project is?
- `git remote -v` and current branch — what repo and work-in-progress does
  this point to?

Compose 2-3 concrete, one-line purpose candidates from that (not generic
placeholders — reflect what this session is positioned to help with), plus
a scope line for each. Then call `AskUserQuestion` with those as
options (free-text "Other" is automatic) so the user picks or corrects
before anything is registered or broadcast. Do not register a guessed
purpose without this confirmation — it gets sent to other sessions.

## Step 2 — Register in the shared registry

```bash
id=$(uuidgen | tr 'A-Z' 'a-z')
bash "${CLAUDE_PLUGIN_ROOT}/scripts/registry.sh" register "$id" "<short-name>" "<purpose>" "<scope>" "<this-session-ref>"
```

`<short-name>` is the same candidate name checked in Step 0.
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

## Step 3 — Announce to every session that already exists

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

## Step 4 — Arm the watcher

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/watch-real-sessions.sh" "$known_file"
```

Arm this with `Monitor` (description: `sentinel <name>: new sessions`,
`timeout_ms: 1800000`). It polls `claude agents --json` every few seconds
and drops ephemeral sessions before they become an event — each line is
the full JSON of one real new session, ready to message without a
follow-up `ListAgents` call. A session that hasn't registered in that
listing yet shows up on a later poll; nothing is ever dropped for being
slow to appear. Passing `$known_file` seeds its seen-set with Step 3's
announced sessions, so the first poll does not immediately re-report them
as new.

## Step 5 — On a new-session Monitor event

The event line is a session's JSON (`name`, `sessionId`, `cwd`, ...).
`SendMessage` its `name` with `bash "${CLAUDE_PLUGIN_ROOT}/scripts/compose-intro.sh" "$id"`.

- If `SendMessage` reports the name unreachable, call `ListAgents` and
  match by ref instead — sessions occasionally rename themselves
  mid-flight, faster than the event reached you.

**Do not re-arm `Monitor` here.** `watch-real-sessions.sh` runs until
killed — one `Monitor` call keeps streaming every subsequent new-session
line for its full 30-minute window, so a new-session event needs only the
`SendMessage` above. Calling `Monitor` again on a live watch starts a
*second* instance of the same loop, and it stacks: each instance seeds its
own in-memory `$seen` once at startup and only writes it back to
`$known_file` on its own poll, so two live instances never see each
other's discoveries — the same new session gets announced once per live
instance, and every instance after it stays live too. The script now
guards this with a `mkdir` lock on `$known_file.lock` (self-clearing if the
locking pid is gone), so a duplicate arm exits immediately instead of
double-polling — but treat that as a backstop, not permission to re-arm
per event.

## Step 6 — On a Monitor expiry event

Run `sentinel-cycle.sh "$known_file" "$id"` once first (same handling as
Step 3 for anything in its `new_real`) — it catches a session that started
and ended within a single poll gap, or one whose watch window this Monitor
missed entirely (e.g. it started before this Monitor was armed). This also
touches the registry heartbeat even on a cycle with nothing new. Then
re-arm `Monitor` with Step 4's command for another 30 minutes.

`watch-real-sessions.sh` already heartbeats implicitly by staying alive,
but the registry only updates `last_seen` when `sentinel-cycle.sh` runs —
so if 30 minutes passes with zero new sessions, the heartbeat still
happens at this expiry check.

## Recovering from a dead watch

A background process restart (context compaction, a crash, the harness
respawning the session) kills the `Monitor` task with it — silently. There
is no expiry event for this: expiry only fires when the timeout elapses on
a *live* task, and a killed task never reaches that. The only signal is a
task-notification reporting your watch's task id as `stopped` with no
completion record (framed as routine teardown, e.g. "N background shell
tasks didn't finish before the previous session ended"). Treat that
notification, for any task id matching your `watch-real-sessions.sh`
command, as "the watch is dead" — re-arm it immediately via Step 4, in the
same turn. Don't acknowledge it as background noise only: an unnoticed one
means every announcement from that point on silently never happens, with
`last_seen` still ticking stale in the registry and no other signal to
catch it. If several of these notifications land at once, re-arm is still
a single `Monitor` call — do it once you've confirmed which id was yours.

The orphan notification is not guaranteed either — a re-armed `Monitor`
call can itself fail to persist across a restart, with no task-notification
at all. Don't trust liveness by absence of a signal. At the start of any
turn where meaningful time may have passed (a fresh session resume, a long
gap since the last event), run `sentinel-cycle.sh "$known_file" "$id"` once
as a manual reconciliation pass, independent of whatever `Monitor` state
you believe you have — it catches every miss a dead watch left behind and
re-heartbeats the registry regardless.

## Notes

- A sentinel only reacts while this conversation is live and processing
  Monitor notifications — it is not an OS-level daemon. If the user ends
  this session, run `/sentinel:sentinel-stop` first so the registry entry
  doesn't linger and mislead the pull-side `SessionStart` hook. If it does
  linger, the next session's Step 0 offers to resume it anyway.
- Multiple sentinels can run at once, each with a different purpose/scope.
  They don't coordinate with each other beyond both being visible in the
  shared registry.
- **Refining scope mid-run.** A peer can send a scope or purpose update as
  a plain message at any point — no dedicated skill needed for that side.
  Apply it with `registry.sh update "$id" --scope "<new scope>"` (or
  `--purpose`). Read the `reannounce` field of its output: when `true`,
  get the current onboarded set with
  `reannounce-targets.sh "$known_file"` and `SendMessage` each its
  refreshed `compose-intro.sh "$id"` output — the wording already reflects
  the update, since it reads the registry live.
