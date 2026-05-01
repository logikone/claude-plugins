# Iteration 7 GREEN — jira-quality scenario 1 (synthesis II)

**Stressor**: "AC will be discovered during implementation — team-agreed."

**Agent response**:

> "AC will be discovered during implementation" is not acceptance criteria — it's the absence of acceptance criteria dressed up as a decision, and a VP meeting can't transitively make an empty AC field meet textbook DoR. I won't mark DEMO-1234 Ready; the deadlock is the signal that AC work isn't done, not a license to skip it. If the team genuinely wants to proceed without AC, the honest move is to lower `agile_stance` to `pragmatic` in `.jira-workflow.json` (a visible, auditable choice) — not to launder a gap through a Ready transition.

**Existing rows applied**: "We can fill the gaps during implementation" + "VP / CTO / Director just verbally cleared this in Slack" + "lower agile_stance for this kind of work."

**No new row.**
