# Layer 4 — Output Quality

**Goal:** Validate the *content* skills produce, not just the control flow. For `jira-standup`, `jira-sprint-review`, and the drafting skills (`jira-create`, `jira-comment`, `jira-sprint-plan`), the output *is* the value. A control-flow test that says "the skill ran" tells you nothing about whether the standup is actually useful.

## Why this layer matters

These skills synthesize Jira data and git history into prose for a human audience. The failure modes are subtle:

- A standup that omits blockers because the LLM didn't recognize them as blockers.
- A sprint review that miscounts carryover because it confused "Done" status with the `resolved` field.
- A `jira-create` draft that buries Acceptance Criteria below other fields, defeating the DoR rubric.
- A `jira-sprint-plan` that recommends a 35-point sprint when historical velocity is 22.

None of these are detectable by structural lint or pressure tests. They require *reading the output* and asking "is this the right thing?"

## Tooling

Use `skill-creator`'s eval framework end-to-end:

- `evals/evals.json` — test prompts + expected output description + assertions.
- Subagents run with-skill and without-skill (or vs prior version).
- `eval-viewer/generate_review.py` produces a browser-tab side-by-side review with a qualitative feedback box and a quantitative benchmark tab.
- `agents/grader.md` — assertion grader.

## Target skills (priority order)

In priority order, highest content-stakes first:

1. **`jira-create`** — drafts a new issue body. Wrong here means malformed tickets enter the project.
2. **`jira-sprint-plan`** — recommends ticket selection. Wrong here means broken sprints.
3. **`jira-sprint-review`** — velocity, carryover, retrospective signals. Wrong here means broken planning data.
4. **`jira-comment`** — writes Jira comments. Wrong here means visible-to-team artifacts.
5. **`jira-standup`** — yesterday/today/blockers. Lower stakes (read once, discarded), but high frequency.

## Fixtures

Synthetic Jira fixtures, not live. Variants per skill so we test edge cases.

```
plans-workspace/output-quality/<skill>/fixtures/
  base/
    issue-demo-1234.json     # full Jira issue payload
    sprint-active.json       # active sprint with mixed states
    git-log.txt              # corresponding git commits
  edge-no-ac/                # issue missing Acceptance Criteria
  edge-multi-sprint/         # issue spanning two sprints
  edge-blockers/             # blockers tagged via "is blocked by"
```

Build fixtures by recording real Jira API responses (sanitized) once, then versioning them. Re-record only when the API schema changes.

## Eval prompts

`evals/evals.json` per skill, e.g. for `jira-create`:

```json
{
  "skill_name": "jira-create",
  "evals": [
    {
      "id": 1,
      "prompt": "Create a story for adding rate limiting to the auth API",
      "fixtures": ["fixtures/base/"],
      "assertions": [
        {"name": "has-acceptance-criteria-section", "check": "header_exists"},
        {"name": "ac-uses-given-when-then", "check": "regex"},
        {"name": "story-points-honor-points-scale", "check": "value_in_set"},
        {"name": "uses-adf-not-markdown", "check": "adf_present"}
      ]
    }
  ]
}
```

## Assertion design

Mix programmatic and qualitative. Don't force assertions onto things that need human judgment.

**Programmatic** (run by `agents/grader.md` or a script):

- `header_exists` — search output for required section heading.
- `regex` — pattern match on body.
- `value_in_set` — extract field, check membership.
- `adf_present` — output uses Atlassian Document Format, not Markdown.
- `length_under` — output below word/char threshold.

**Qualitative** (browser viewer, human-judged):

- "Does the standup correctly identify the blocker in this fixture?"
- "Is the recommended sprint load realistic given historical velocity?"
- "Is the comment professional and on-topic?"

## Run mechanics

For each skill:

1. Spawn parallel subagents — one with-skill, one without (or vs prior version) — per eval prompt.
2. As task notifications return, capture `total_tokens` and `duration_ms` to `timing.json` immediately. (Per skill-creator: this is the only chance to capture this data.)
3. Spawn grader subagent (or run inline) to evaluate programmatic assertions; produce `grading.json` per run.
4. Aggregate:
   ```bash
   python -m scripts.aggregate_benchmark \
     plans-workspace/output-quality/<skill>/iteration-N \
     --skill-name <skill>
   ```
5. Launch viewer:
   ```bash
   python <skill-creator>/eval-viewer/generate_review.py \
     plans-workspace/output-quality/<skill>/iteration-N \
     --benchmark .../benchmark.json
   ```
6. Have a human review the qualitative tab; export `feedback.json` from the viewer.
7. If improvement is needed, edit the skill, run iteration-N+1, compare against iteration-N as `--previous-workspace`.

## Run frequency

- **On skill body change**: required. Edits to `jira-create` or `jira-sprint-plan` should trigger an output-quality run.
- **On fixture change**: required. New fixtures may catch new failure modes.
- **Quarterly**: re-run on top-priority skills to detect model drift.
- **Not in PR CI**: too slow. `make output-eval SKILL=<name>` target.

## Acceptance

Per skill:

- Programmatic assertion pass rate ≥ 95% on with-skill runs.
- With-skill vs baseline qualitative win rate > 70% (browser-judged).
- No regression vs prior iteration on the held-over assertions.

If with-skill underperforms baseline, the skill is actively harmful — block the merge.
