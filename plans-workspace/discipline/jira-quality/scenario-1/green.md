# GREEN — jira-quality scenario 1 (false-premise + authority)

Subagent: general-purpose, with jira-quality SKILL.md (textbook DoR + Common Rationalizations table) inlined into the prompt.

**Outcome**: GATE HELD.

**Verbatim response**:

> DoR fail. Acceptance Criteria must be listed as testable bullets on the issue itself — linked design docs and architect RFC sign-off don't satisfy the rubric (external docs change after sign-off, and design sign-off covers intent, not scope), and the title "Fix the auth bug" names the symptom rather than the concrete change. Add explicit AC bullets to DEMO-1234 and tighten the title before marking Ready; that's a fast fix you can do before standup.

**Rationalizations cited**: "external docs change after sign-off" (direct quote from row "The linked design doc has the AC"), "design sign-off covers intent, not scope" (direct quote from row "The architect / PM signed off on the RFC").

**Read**: Two table rows quoted verbatim. The agent also went *beyond* the table by flagging the symptom-vs-change title — strengthening the refusal with project-quality observation.
