# Layer 6 — Hook + Agent Contract Tests

**Goal:** Test the two surfaces that aren't skills — bash hook scripts and LLM subagents — using approaches appropriate to each. Conflating these with skill testing is a major source of confusion in earlier layers; they need their own discipline.

## Why this layer matters

Hooks and agents are the *plumbing* under the skills. Bugs here are doubly invisible:

- Hooks fail silently. `context-monitor.sh` once produced user-visible noise via `systemMessage` (memory 954, 960). Without contract tests we discovered this only because a user complained.
- Agents drift. `jira-quality-checker` was missing the Dependencies DoR criterion (memory 974). Every DoR-dependent skill silently degraded until manual audit caught it.

## Surface 1 — Hook scripts

`plugins/jira-workflow/hooks/scripts/` — bash. Contracts are simple: stdin/env in, JSON on stdout, exit code, side effects.

### Hooks in scope

| Hook                 | Event              | Contract                                                                                 |
|----------------------|--------------------|------------------------------------------------------------------------------------------|
| `session-start.sh`   | `SessionStart`     | Reads git state, emits initial context as `hookSpecificOutput.additionalContext`, exit 0 |
| `context-monitor.sh` | `UserPromptSubmit` | Conditionally emits a Jira-suggestion context, **never** `systemMessage` (memory 960)    |
| `branch-detector.sh` | `PostToolUse:Bash` | Detects branch state changes, emits trailer-validation hints                             |

### Test harness

Use `bats` or hand-rolled shell tests. Each test:

1. Sets up a fake project dir with controlled git state.
2. Sets `$CLAUDE_PROJECT_DIR` to it.
3. Pipes the hook's expected stdin payload (per Claude Code hook spec).
4. Runs the hook with `timeout 5s`.
5. Asserts on stdout JSON shape, exit code, runtime under threshold.

```
ci/hook-tests/
  fixtures/
    project-clean/         # git repo with no uncommitted changes
    project-on-branch/     # on feat/DEMO-1234-foo
    project-no-jira/       # on feat/something-without-ticket
    project-excluded/      # on main / release/* (per branch_excludes)
  test_session_start.bats
  test_context_monitor.bats
  test_branch_detector.bats
```

### Concrete test cases

**`session-start.sh`** (mirrors memory 962)

- On clean project, emits `hookSpecificOutput.additionalContext` containing branch name and current Jira ticket if detectable.
- Output JSON parses; no extra fields.
- Exit 0 even when no Jira ticket is detected (silent success).

**`context-monitor.sh`** (mirrors memory 960, 964 — regression tests)

- Output is *always* via `hookSpecificOutput.additionalContext`, *never* `systemMessage`. (Regression test for the silent-injection fix.)
- `timeout 5` on the inner `git log` call honored — feed a fake-slow git stub and assert the hook still returns within 6s. (Regression test for memory 963.)
- On a branch with a Jira ticket, emits no suggestion (already-linked state).
- On a branch without a Jira ticket and recent code changes, emits a `jira-find` suggestion.
- On `branch_excludes` match (e.g. `main`, `release/*`), emits nothing.

**`branch-detector.sh`**

- After `git checkout` Bash call, detects branch change and emits trailer hint.
- Honors `user_prefix` from `.jira-workflow.local.json`.
- Honors `branch_excludes` from `.jira-workflow.json`.

### Run frequency

In PR CI. Total runtime target < 10s for the full suite.

## Surface 2 — Agent contract tests

`plugins/jira-workflow/agents/` — `jira-quality-checker.md`, `jira-context-analyzer.md`. These are LLM subagents the skills dispatch.

### Why agents need their own tests

An agent is effectively a function with a prompt-shaped signature. Its body is prose, but its behavior is functional: given input, produce structured output that downstream skills consume. If the agent drifts, every skill that calls it silently degrades.

For `jira-quality-checker` specifically, **the rubric is the contract**. If the agent forgets the Dependencies criterion (as in memory 974), every DoR check across the plugin produces wrong results — and no skill-level test will see it because each skill correctly delegates.

### Test approach

Per-agent rubric tests. Save inputs + expected-output assertions; run the agent via `Agent({subagent_type, prompt})`; grade structured output against the assertions.

```
ci/agent-tests/
  jira-quality-checker/
    cases/
      complete-issue.json        # all DoR met → expected: Ready
      missing-ac.json            # AC missing → expected: Not Ready, gap=AC
      missing-dependencies.json  # regression for memory 974
      missing-points.json        # Story points missing
      vague-ac.json              # AC present but not Given/When/Then
    grader.md                    # rubric assertion grader
  jira-context-analyzer/
    cases/
      branch-with-ticket.json
      branch-without-ticket.json
      ambiguous-description.json
    grader.md
```

### Concrete `jira-quality-checker` cases

The agent's contract is "evaluate against the DoR rubric and produce a structured gap report." Tests verify each rubric criterion gets evaluated:

| Case                    | Input                            | Assertion                                                                  |
|-------------------------|----------------------------------|----------------------------------------------------------------------------|
| `complete-issue`        | full DoR met                     | `ready: true`, `gaps: []`                                                  |
| `missing-ac`            | no AC                            | `ready: false`, `gaps` includes `acceptance_criteria`                      |
| `missing-dependencies`  | no Dependencies block            | `ready: false`, `gaps` includes `dependencies` (regression for memory 974) |
| `missing-points`        | no story points                  | `ready: false`, `gaps` includes `story_points`                             |
| `vague-ac`              | AC present but vague             | on `textbook` stance, `ready: false`; on `pragmatic`, warns only           |
| `unconventional-format` | AC in prose, not Given/When/Then | flags formatting concern                                                   |

Each case is a fixture issue payload + a list of expected entries in the agent's output report.

### Concrete `jira-context-analyzer` cases

The agent's contract is "given branch + commits + recent edits, find or suggest a Jira ticket."

| Case                    | Input                                    | Assertion                                                        |
|-------------------------|------------------------------------------|------------------------------------------------------------------|
| `branch-with-ticket`    | branch `feat/DEMO-1234-foo`               | suggests DEMO-1234, confidence high                               |
| `branch-without-ticket` | branch `feat/cleanup`, edits in auth dir | searches Jira with relevant terms; no false-confident suggestion |
| `ambiguous-description` | "fix the thing" + no branch hint         | refuses to guess; asks for clarification                         |

### Run mechanics

For each case:

1. Construct the agent prompt with the case's input embedded.
2. `Agent({subagent_type: "jira-quality-checker", prompt})`.
3. Parse the agent's structured output.
4. Run grader against assertions.
5. Aggregate pass/fail per rubric criterion.

Save outputs and grading to `ci/agent-tests/<agent>/results/<date>/`.

### Run frequency

- **On agent change**: required. Edit to either agent triggers full case sweep.
- **On rubric / DoR criteria change in shared config**: required.
- **Weekly**: re-run to detect LLM model drift.
- **Not in PR CI for unrelated changes**: too slow. `make agent-test AGENT=<name>` target.

## Acceptance

Hooks:

- Bash test suite passes against `main` HEAD in < 10s.
- Each hook has a regression test for the most recent bug it caused (e.g. `systemMessage` → `additionalContext` for `context-monitor.sh`).

Agents:

- Each rubric criterion has at least one positive and one negative test case.
- Pass rate ≥ 95% per agent across all cases.
- New rubric criteria require new test cases before merge.
