# Description Triggering Eval Sets

This directory holds eval sets used to measure whether each jira-workflow
skill *fires when it should* and *doesn't fire when it shouldn't*. Layer 2
of the testing strategy — see `plans/02-description-triggering.md` for the
full rationale.

## Structure

```
plans-workspace/triggering/
  README.md                   ← this file
  <skill-name>/
    eval-set.json             ← committed: 20 prompts (~10 trigger, ~10 near-miss)
    iteration-N/              ← gitignored: per-run output from run_loop.py
    report.html               ← gitignored: generated report
```

## Authored eval sets (priority pairs)

| Skill        | Prompts | Confusion sibling            |
| ------------ | ------- | ---------------------------- |
| jira-quality | 20      | jira-groom (single vs sweep) |
| jira-pr      | 20      | jira-transition              |
| jira-create  | 20      | jira-comment                 |
| jira-comment | 20      | jira-create                  |
| jira-find    | 20      | jira-suggest (cross-plugin)  |
| jira-done    | 20      | jira-transition              |
| jira-align   | 21      | jira-groom, jira-sprint-plan |
| jira-cron    | 20      | jira-routine (in-session)    |
| jira-routine | 20      | jira-cron (cloud)            |

## Skills still needing eval sets

`jira-standup`, `jira-sprint-review`, `jira-sprint-plan`, `jira-groom`,
`jira-setup`, `jira-transition`, `jira-sprint`, `jira-start`. These are
intentionally deferred — the priority pairs above carry the highest
user-facing routing risk per `plans/02-description-triggering.md`.

## Why this directory contains *only* eval sets, not run results

Per the plan, the eval-loop run is **operator-driven**, not CI-gated. Each
skill takes ~10 minutes of paid Claude API calls to evaluate (`runs_per_query=3`
× 20 prompts × up to 5 iterations). That cost and runtime profile makes it
unfit for PR CI. Operators run the loop on description changes or
quarterly to detect drift.

This means **trigger rates have not been empirically measured against
`main` HEAD** — the per-skill 90% / 10% acceptance from the plan is a
target for when an operator runs the eval, not a precondition for "Layer 2
infrastructure complete". The infrastructure (eval sets, Makefile target,
documentation) is what Layer 2 ships.

## Running an eval

From the repo root:

```bash
make trigger-eval SKILL=jira-quality
```

This invokes `skill-creator`'s `run_loop.py` with the right paths. The
loop writes outputs to `plans-workspace/triggering/<skill>/iteration-N/`
and opens an HTML report at the end. Pick the `best_description` from the
JSON output and apply to the skill's SKILL.md frontmatter.

## Authoring conventions

- 20 prompts per skill, ~10 should-trigger and ~10 should-not-trigger.
- Should-trigger prompts vary in register: formal, casual, shorthand.
- At least one should-trigger prompt mimics the confusion-sibling phrasing
  to force the description to disambiguate.
- Should-not-trigger prompts are *near-misses*, not obviously irrelevant.
  At least one targets each confusion sibling explicitly. A failed
  near-miss is more diagnostic than a failed easy negative.
- Realistic prose: file paths, ticket keys, casual speech, abbreviations.
- Never include a prompt that's so generic two skills could legitimately
  both fire (e.g. "do something with DEMO-1234"). Specificity is the test.
