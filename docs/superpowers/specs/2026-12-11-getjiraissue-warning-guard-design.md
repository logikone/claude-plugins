# Read warning for getJiraIssue (issue 6)

## Goal

Tell a skill to use `issue_brief` when it reads one issue with `view: full` or `fields: ["*all"]`.
The warning never blocks the call.

## Behavior

1. The guard matches the read tool of both connectors:
   `mcp__claude_ai_Atlassian(_MCP)?__getJiraIssue`.
2. The call is wide when `view` is `full`, or when `fields` is an array with an element `*all`, or
   when `fields` is the string `*all`. The match is exact: no trim, no case folding, no comma split.
   A miss costs only a hint.
   Any other call passes with no action. This includes `view: evidence` and a V1 call with no
   `fields`. A later release can widen the match after a check of the V1 default.
3. A wide call runs normally. The guard adds one warning line to the result of the call when the read succeeds. A failed read (`isError`) passes unchanged, because a hint beside an error message would mislead.
   The line is a hint, not an error. It reads: "If you need only the summary, status, points, or sprint,
   use `issue_brief`. It returns a short summary of them." The hint states no size, because no test
   checks one. Some skills read all fields on purpose, for DoR
   and field discovery. The guard warns on those calls too, because it keeps no state. The hint wording
   fits both cases.
4. A repo with no `.jira-workflow.json` gets no action. This is the same scope rule as the create guard.
5. The guard fails open. A fault in the guard lets the call pass. The hook has no `.catch`.
6. The guard makes no Jira call and writes no cache file.

## Design

- New function `isWideRead(e)` in `hooks/lib/guard.ts`. It is pure and has no I/O.
- New handler `installReadWarning(on)`, called from `installGuard`. It registers `on('tool.call', { tool: READ })`.
- The handler runs `next(e)` outside every `try`, as the create guard does.
  A failed read is never run twice.
- The **read warning** has its own term in `CONTEXT.md`. The code sits in `guard.ts`, but the name is not "guard".
- The warning text is one exported constant, `WIDE_READ_WARNING`.

## Open question for the owner

The create guard has two channels: a deny, and a toast that only the user sees.
A warning must reach the model, because the model picks the skill step. A toast does not.

Decision of the owner: append a text block to the tool result that `next(e)` returns.
Build step 1 is a probe. A test runs the real hook against a fake `getJiraIssue` and records the
shape of the result that `next(e)` returns.

Probe result: the engine gives a tool call the result `{ result: [text blocks] }`, and it rejects a
`{ content }` result. The guard appends one text block to `result`. No fallback is needed.

The tests in `read-warning.test.ts` assert the `result` shape.

## Out of scope

- Codex. The Codex guard covers only the create tool. A Codex warning needs a new PostToolUse
  hook in `server/guard.ts`.
- A match of a V1 call with no `fields`, and of `view: evidence`.

File one follow-up issue for both deferrals after the PR merges, so the issue can cite the merged code.
Title: "Extend the read warning: Codex hook and V1/evidence match".
- A deny mode. The issue says warn only.
- A change to any skill. Skills that read with `view: full` stay as they are.

## Tests

Write each test first and confirm red.

- A wide call returns the result of the call plus the warning. Cover `view: full` and `fields: ["*all"]`, on V1 and V2.
- A narrow call passes unchanged.
- A call in a repo with no `.jira-workflow.json` passes unchanged.
- A fault in the guard lets the call pass unchanged.
- A failed read runs once, and the error result stays intact with no warning added.

Reuse the fakes in `connector-world.ts`, `jira-world.ts`, and `fake-ctx.ts`.

## Release

Bump `jira-workflow` with `ci/bump.sh jira-workflow patch`, then run `ci/gate.sh`.
Run `claude plugin test` and the `bun test` files, because the change touches the guard.
The PR closes issue 6. Use the `feat` commit type.
