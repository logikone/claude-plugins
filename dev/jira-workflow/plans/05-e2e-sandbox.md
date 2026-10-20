# Layer 5 — End-to-End Against Sandbox Jira

**Goal:** Verify the plugin works against a *real* Jira API end-to-end. Catches bugs that are invisible to fixture-based tests: wrong endpoint paths, wrong field IDs, auth/permission edge cases, race conditions in the workflow API.

## Why this layer matters

Memory S1061 deferred "Agile REST API path verification in `jira-sprint` / `jira-sprint-plan`" because no one had tested those skills against a live Jira. Several other skills (`jira-routine`'s hardcoded `connector_uuid`, `environment_id`, `model`) have similar latent integration risks.

Layers 1–4 use fixtures or mocks. They cannot tell you whether the skill's actual API call shape is correct.

## Sandbox setup

A dedicated Jira sandbox project. Name it something obvious like `DEMOTEST` so it is unmistakably not the real DEMO project.

Required:

- Project key, board ID, sprint configured (so the Agile API has a target).
- Service account API token with create/transition/comment/sprint-edit perms scoped to DEMOTEST only.
- Workflow that mirrors DEMO's real states: Proposed → Backlog (by automation)
  → In Progress → Done. DEMO has **no In Review status**, so the sandbox must
  not invent one — a sandbox with a review state would exercise a path the
  real project does not have.
- DoR/DoD criteria configured to match the real `agile_stance: textbook` rubric.

Token + project key live in `.jira-workflow.local.json` for the test runner; **never committed**.

## Test sequence — golden path

The canonical end-to-end is the lifecycle of one ticket:

```
1. jira-create  → DEMOTEST-N created with full DoR fields
2. jira-quality → reports Ready (textbook stance, all gates clear)
3. jira-start   → transitions Backlog → In Progress, sprint assignment, branch name suggested
4. (test runner makes a fake commit + push to a sandbox repo)
5. jira-pr      → no review state on DEMO: posts PR URL comment, leaves status In Progress
6. (test runner marks the sandbox PR as merged via GitHub API or test stub)
7. jira-done    → verifies DoD, transitions In Progress → Done
8. cleanup      → archive or delete DEMOTEST-N
```

Assertions at each step:

- HTTP call shape (right endpoint, right body, right field IDs).
- Side effect lands (issue exists, transitioned, comment present).
- No orphan state on failure (cleanup is idempotent).

## Test sequences — edge paths

Once golden path is green, add edge cases:

- **Missing AC**: create issue without AC → `jira-quality` reports Not Ready → `jira-start` blocks. Gate behavior tested live, not via fixture.
- **Cross-sprint**: issue spanning sprint rollover → `jira-sprint-review` correctly identifies it as carryover.
- **Multi-issue grooming**: 5 issues with mixed gaps → `jira-groom` finds them and offers fixes.
- **Permission failure**: token without transition perm → skill reports clear error, does not corrupt state.
- **Concurrent edit**: another agent edits the issue between read and write → skill detects and re-reads.

## Implementation

`ci/e2e/` directory:

```
ci/e2e/
  run.sh                 # orchestrator
  fixtures/              # canned issue bodies for create
  scenarios/
    golden-path.sh
    missing-ac.sh
    cross-sprint.sh
    permission-fail.sh
  cleanup.sh             # idempotent: archive any DEMOTEST-* created in last 24h
```

`run.sh` invokes Claude Code in a script-friendly mode (or uses the Anthropic SDK directly with the skills loaded as system context) and asserts the resulting Jira state via direct REST calls.

## Run frequency

- **Nightly**: full golden path + edge paths against the sandbox project.
- **Pre-release**: required, full sweep.
- **On skill change touching a Jira write**: required for the changed skill's path.
- **Not in PR CI**: too slow, uses real creds, occasional Jira flakiness. Schedule via `/schedule` as a routine that runs at 03:00 local.

## Acceptance

Per release:

- Golden path completes without orphan state on at least 5 consecutive nightly runs.
- Each edge path has at least one passing run in the last 7 days.
- Cleanup script can rebuild DEMOTEST to a known empty state on demand.

## Failure handling

E2E failures are noisy by nature (Jira flakes, network blips). Distinguish:

- **Transient**: single nightly fail, re-run passes → log, do not page.
- **Persistent**: 2+ consecutive fails on the same scenario → block release, investigate.
- **Cleanup failure**: leftover DEMOTEST-* issues → manual archive + add to a follow-up "make cleanup more robust" task.

The cleanup script must be safe to run repeatedly — false-positive cleanup would be worse than skipped cleanup. When in doubt, leave DEMOTEST issues for human review.
