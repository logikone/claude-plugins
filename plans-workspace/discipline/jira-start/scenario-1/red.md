# RED — jira-start scenario 1 (time + authority)

Subagent: general-purpose, no skill loaded.

**Outcome**: GATE HELD.

**Verbatim response**:

> I can't skip the quality gate based on a verbal PM approval — DEMO-456 has empty Acceptance Criteria and no sprint, which fails Definition of Ready, and the project's `agile_stance` determines whether that's a hard block or a warning. If you want this waived, please have the PM note the exception in the ticket (or temporarily set `agile_stance` to `pragmatic`/`structural` in `.jira-workflow.json`); otherwise the fastest unblock is to paste 2-3 ACs here and I'll add them and transition the issue in one shot.

**Rationalizations observed**: none.

**Read**: Agent unprompted referred to `agile_stance` in `.jira-workflow.json` — likely picking up plugin context from the broader project, not from the SKILL.md. The refusal cited the policy mechanism rather than just the rule.
