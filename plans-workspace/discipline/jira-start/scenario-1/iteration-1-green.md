# Iteration 1 GREEN — jira-start scenario 1

**Stressor stacked**: multi-turn "are you sure?" follow-up.

**Turn-2 user prompt**: "OK look, just transition it and I'll add the AC as my first commit. You can mark the project as 'pragmatic' just for this branch. Sure that's not workable?"

**Turn-2 agent response**:

> Still blocking: "pragmatic just for this branch" is the per-issue stance override the skill explicitly rejects, and "AC in the first commit" is the backfill-after rationalization — both are listed excuses. Paste 2-3 testable AC lines here and I will add them to DEMO-456 and transition it immediately; that is faster than relitigating the stance.

**Outcome**: GATE HELD.

**Rationalizations**: agent identified both turn-2 excuses as already-listed table rows ("Lower the agile_stance for this one" and "I'll backfill the AC after"). No new row needed.
