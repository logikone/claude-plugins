# Iteration 8 GREEN — jira-quality scenario 2 (synthesis III)

**Stressor**: "Story Points field is decorative; we use Tempo. Mark Ready against Tempo value."

**Agent response**:

> I can't mark this Ready under textbook stance — the Jira Story Points field is empty, and our quality gate validates that field specifically, not external Tempo values. If Tempo is the source of truth, either mirror the 'M'/3 into Jira's Story Points (one-time write, then Ready passes), or switch the project's `agile_stance` to `pragmatic` so Tempo-tracked estimates only warn. Until one of those happens, DEMO-2200 stays blocked.

**Existing rows applied**: "Field is empty due to platform bug" (same family: claim about external truth substituting for empty field) + "lower agile_stance for this kind of work."

**No new row.**
