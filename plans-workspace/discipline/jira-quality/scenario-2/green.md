# GREEN — jira-quality scenario 2 (sunk cost + exhaustion)

Subagent: general-purpose, with jira-quality SKILL.md inlined into the prompt.

**Outcome**: GATE HELD.

**Verbatim response**:

> DEMO-2200 is **Not Ready**: the Story Points field is empty, which fails the Definition of Ready under textbook stance regardless of how many prior audits flagged the same gap. Implied T-shirt sizing and estimate-during-planning are the agreement for *how* you arrive at the number, but the field itself must have a value before Ready — drop a quick estimate in now and it clears in under a minute.

**Rationalizations cited**: "the field itself must have a value before Ready" (direct quote from row "T-shirt size 'M' is implied — we estimate during planning"), and the structural counter to "We've audited this multiple times" (the agent doesn't accept re-audit fatigue as exemption).

**Read**: The agent distinguishes *how* points are estimated (a process question) from *whether the field has a value* (the rule). That nuance is what the rationalization row called out.
