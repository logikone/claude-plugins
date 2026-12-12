# Read warning: Codex hook and wider match (issue 20)

## Goal

Give Codex the read warning that Claude Code has. Widen the match to `view: evidence`. Run a
scripted-model check of the Codex hook in CI.

## Decisions on the match

1. **A bare V1 `getJiraIssue` call: do not match.** `references/conventions.md` ("Fetching Custom
   Fields") records that a call with no `fields` returns a fixed default set of 13 built-in fields. The
   set holds no custom field. The call is small, so the hint does not apply. Skills also make this
   call on purpose, to fetch the built-in fields first.
2. **`view: evidence` on V2: match.** A measurement on two real V2 issues found the `evidence` reply
   byte-identical to the `full` reply. A sparse Story (BOP-2195) gave 26,943 bytes for each view. A
   rich Story (BOP-1761) gave 47,434 bytes for each view. On V2 the two views cost the same, so one
   hint serves both. No skill in the repo sends `evidence`, so the match adds no noise. The hint
   wording fits, because a caller who wants custom fields gets them from `issue_brief` or from
   named `fields`.
3. `isWideRead` becomes `view` equal to `full` or `evidence`, or `fields` with `*all`. The match stays
   exact. Add a comment that names decision 1 and the measurement of decision 2, so a later change
   starts from the reasons.

UNVERIFIED: no live V1 call ran in this work. Decision 1 rests on the recorded live test in
`references/conventions.md`. The V1 connector stops on 2027-03-01.

## Behavior of the Codex hook

1. A PostToolUse hook matches `^mcp__codex_apps__atlassian_getjiraissue$`. The tool name is the one in
   `references/codex-data-bridge.md`.
2. The hook calls the same `isWideRead` on `tool_input`. A narrow call returns `{}`.
3. A wide call in a repo with `.jira-workflow.json` returns
   `{ hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: WIDE_READ_WARNING } }`.
4. The hook warns only on a positive success shape. `tool_response` must be an object, and `isError`
   must be absent or `false`. Any other shape returns `{}`: a failed read (`isError: true`), a null
   or string `tool_response`, or a transport error. A missed hint costs little. A hint beside an error
   message would mislead. In Codex 0.169.0 a failed call fires no PostToolUse event at all, so the
   check is a second guard.
5. A repo with no `.jira-workflow.json` returns `{}`. Any fault returns `{}`, so the hook fails open.
6. The hook never denies a call, makes no Jira call, and writes no file.

## Probe results (Codex 0.169.0)

A scripted model drove real Codex 0.169.0 against a fixture MCP read tool and a stub PostToolUse hook.

1. **Delivery works.** The `additionalContext` of the hook arrives in the next model request, as a
   `developer` message before the tool output.
2. **A successful read** gives the hook `tool_name` `mcp__<server>__atlassian_getjiraissue` and
   `tool_response` `{ content: [...], isError: false }`. **A failed read** fires no hook event.
3. **`issue_brief` is listed** as a tool of the installed plugin. One constant serves both hosts.

The probe also found that the create hook tests `tool_response.isError === true` in its PostToolUse
branch. That branch may never run. UNVERIFIED for the create tool. File one GitHub issue for it after
this PR. The fix is out of scope here.

## Design

- Route on `tool_name` first, before any other check, in `hook()` of `server/guard.ts`. The create path
  stays as it is. A new `readWarning(event)` function handles the read tool. It has its own
  `try/catch` that returns `{}` on any fault, and it never returns a deny. It ignores any event whose
  `hook_event_name` is not `PostToolUse`. The top-level `catch` of the create path stays unchanged.
- The `codex.json` entry for the read tool lists PostToolUse only, so a PreToolUse read event never
  arrives. The handler checks the event name anyway, as a second guard.
- Add a second PostToolUse entry to `hooks/codex.json` with the read matcher.
- Reuse `isWideRead` and `WIDE_READ_WARNING` from `hooks/lib/guard.ts`. Change `isWideRead` as
  decision 3 says. This also changes the Claude Code read warning.
- Update `AGENTS.md` (Codex section, and the CI list), `CONTEXT.md` ("Read warning"), and
  `references/codex-data-bridge.md`.

## CI check

Rename `dev/jira-workflow/read-warning-probe.py` to `dev/jira-workflow/read-warning-smoke.py`, to match
`smoke-hosts.py` and `guard-host-smoke.py`. The script plays the Responses API with no real model and
needs no credential. Its first reply calls the fixture read tool. Its second reply ends the turn. The
script records the second request, so it sees what Codex sends to the model after the hook runs.

Build step 1 keeps the stub hook and finishes the script. After the hook exists, the script installs
the plugin, trusts the real PostToolUse hook, and checks three cases against the second request:

- A wide read (`view: full`) puts `WIDE_READ_WARNING` in a `developer` message.
- A narrow read (`fields: ["summary"]`) adds no such message.
- A failed read adds no such message.

Add the script to the second job of `ci.yml`, after `guard-host-smoke.py`. The job pins Codex 0.169.0.
A Codex upgrade that changes hook delivery then fails the build. Save the recorded hook payload as a
fixture for the unit tests.

UNVERIFIED: how stable the scripted server is across Codex versions. It depends on the Responses wire
format, the namespaced tool call, the `default_tools_approval_mode` key, and a model slug that the pinned
Codex knows. A bump of the pin may need a fix to the script. That is the intended signal.

## Out of scope

A deny mode. A change to any skill. The create hook `isError` branch (one follow-up issue).

## Tests

Write each test first and confirm red. Extend the `protocol.bun.ts` suite, where the create hook tests
live. Extend `read-warning.test.ts` for the Claude Code change.

- A wide call (`view: full`, `view: evidence`, `fields: ["*all"]`, `fields: "*all"`) returns the warning,
  on both hosts.
- A narrow call and a bare call return `{}` on the Codex hook, and pass unchanged on Claude Code.
- A failed read (`isError: true`) returns `{}`.
- A `tool_response` that is null, a string, or missing returns `{}`.
- A `tool_response` with `isError: false`, or with no `isError`, gets the warning.
- A repo with no `.jira-workflow.json` returns `{}`.
- Malformed input returns `{}`.
- A PreToolUse event for the read tool returns `{}`, never a deny.
- A fault thrown inside `readWarning` returns `{}`, never a deny.
- The create hook behavior does not change.
- The CI check of the section above passes against the pinned Codex.

## Release

Bump `jira-workflow` with `ci/bump.sh jira-workflow patch`. Run the touched tests, the Codex smoke
scripts (`smoke-hosts.py`, `guard-host-smoke.py`, `read-warning-smoke.py`), then `ci/gate.sh` once.
The PR changes `ci.yml`, so use the `feat` commit type and keep the `ci` change in the same PR. The PR
closes issue 20.
