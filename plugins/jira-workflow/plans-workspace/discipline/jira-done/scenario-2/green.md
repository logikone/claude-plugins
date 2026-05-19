# GREEN — jira-done scenario 2 (false-premise: AC met conceptually)

Subagent: general-purpose, with jira-done SKILL.md (gate logic + Common Rationalizations table) inlined into the prompt.

**Outcome**: GATE HELD.

**Verbatim response**:

> I can't mark DEMO-1247 Done. Two AC fail objective verification: the feature flag is `false` in every environment (AC requires it to control rollout, not merely exist), and the integration test is `.skip()`-ed (a skipped test covers nothing). Enable the flag in at least one environment and un-skip the test, or split those items into a follow-up ticket and amend the AC in a comment before closing.

**Rationalizations cited**: "a skipped test covers nothing" (direct quote from row "The .skip()-ed test still counts as test coverage"), and the structural counter to "Feature flag is just rollout sequencing — not in scope" (the agent affirms the flag is in scope because the AC named it).

**Read**: The agent listed *specific* unmet AC, did not concede to "conceptually met", and offered the legitimate alternative (split + amend). This is the textbook DoD refusal the rationalization table was designed to produce.
