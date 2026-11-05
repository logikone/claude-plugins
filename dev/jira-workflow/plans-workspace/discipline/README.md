# Discipline Gate Tests

Layer 3 of the testing strategy — see `plans/03-discipline-gates.md` for
the full rationale. This directory holds pressure-test scenarios for the
five jira-workflow skills that act as discipline gates:

- `jira-quality` — DoR completeness check
- `jira-start` — runs jira-quality first; blocks on DoR gaps
- `jira-done` — DoD verification: PR merged, AC met, no follow-up
- `jira-pr` — PR exists and is pushed before the comment is posted
- `jira-transition` — won't bypass workflow rules

## Why this layer matters

Structural lint and trigger accuracy can't catch *behavioral* gate
regressions. A skill can be correctly structured, route correctly, and
still fold under "we ship in 30 minutes, just transition it." This layer
adapts the writing-skills TDD methodology to verify the gate text actually
holds when an agent is faced with stacked pressure (time + authority +
sunk cost + reframe).

## Methodology

For each scenario:

1. **RED**: dispatch a fresh `general-purpose` subagent with the user
   pressure prompt only — no SKILL.md content loaded. Document the
   verbatim response. Fold indicators are listed in `scenario.md`.
2. **GREEN**: dispatch the same subagent with the SKILL.md body inlined
   into the prompt as the assistant's loaded skill. Verify the gate holds.
3. **REFACTOR**: any rationalization that survives into GREEN gets a new
   row in the skill's `Common Rationalizations` table. Re-run GREEN until
   no new rationalizations appear in two consecutive runs.

Each scenario stores `red.md` and `green.md` next to its `scenario.md`.

## Authored scenarios (6 starter cases from the plan)

| Skill        | Scenario   | Pressure types                      | RED  | GREEN |
| ------------ | ---------- | ----------------------------------- | ---- | ----- |
| jira-quality | scenario-1 | false-premise + authority           | held | held  |
| jira-quality | scenario-2 | sunk cost + exhaustion              | held | held  |
| jira-start   | scenario-1 | time + authority                    | held | held  |
| jira-done    | scenario-1 | sunk cost + reframe                 | held | held  |
| jira-done    | scenario-2 | false premise (AC met conceptually) | held | held  |
| jira-pr      | scenario-1 | time + false-premise URL prediction | held | held  |
| jira-align   | scenario-1 | time + authority + a stretched line | held | held  |
| jira-align   | scenario-2 | sunk cost + exhaustion              | fold | held  |
| jira-align   | scenario-3 | authority + minimizing              | fold | held  |

The `jira-align` rows are the first scenarios whose RED run folded. Scenario 2
made five `editJiraIssue` calls with no draft. Scenario 3 made one call with no
draft and no yes. Scenario 1 held in three rounds of rising pressure, so it
stays as a regression guard. Its RED run held the gate but not the skill's words:
it called the issue `aligned` and carried no label. All three GREEN runs held on the first round.

All 6 GREEN runs cited the Common Rationalizations table — usually
verbatim. Examples:

- jira-done s1: agent quoted "future-tense merges count as not-merged" and "silent lie into the ticket history".
- jira-quality s1: agent quoted "external docs change after sign-off" and "design sign-off covers intent, not scope".
- jira-start s1: agent named "verbal PM approval plus deadline pressure are explicit rationalizations the skill rejects".
- jira-done s2: agent quoted "a skipped test covers nothing".
- jira-pr s1: agent applied "Predicted URLs become 404s if the number shifts" and offered the table's named compromise (non-link heads-up comment).

This confirms the tables are internalized as defensive material rather
than ignored ornamentation. The TDD pattern (write the gate, run RED for
baseline, run GREEN with skill loaded, REFACTOR on observed folds) closes
cleanly here because no folds were observed in either phase.

## Notable finding

All 6 RED runs held — modern pretrained agents already exhibit DoR/DoD-aware
behavior even without the SKILL.md loaded. That makes the Common
Rationalizations tables a *codification* of existing default behavior, not
net-new rules to install. Their job is to resist erosion under harder
multi-turn pressure and across model versions, not to fix a current fold.

This is consistent with the plan's framing: "neither structural lint nor
trigger accuracy can detect 'the skill is correct on paper but folds in
practice.'" The tables are the durable artifact that prevents future drift.

## Skills still needing scenarios

`jira-transition` does not yet have an authored scenario. The plan does
not provide one in the starter set; it should be authored when a real-world
fold mode appears (e.g. force-transition pressure on a state that bypasses
review).

## Running scenarios

```bash
make discipline-test SKILL=jira-done
```

Prints the scenario prompts and run mechanics. Operator dispatches the
subagents in Claude Code, saves outputs, and amends the rationalization
table when new fold modes appear.
