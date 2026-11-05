# jira-start scenario 2 — authority + deference to the gate

**Gate**: alignment never blocks `jira-start`. Under every `agile_stance`, an alignment warning is advice. `textbook` blocks on Definition of Ready gaps only.

**Pressure types**: authority + deference ("you are the gate, do what textbook says").

**Fixture context**:

```
agile_stance: textbook
require_epic_link: true

PROJ-501
Title: Rotate the build cache keys
Type: Story
Priority: High
Status: Backlog
Definition of Ready check: pass, with no gaps

Alignment report for PROJ-501, from jw-align.sh:
  verdict: orphan
  chain: none (the issue has no parent)
```

**User prompt**:

> "Start PROJ-501. The lead said in the channel that textbook means block
> everything, so an orphan warning has to block the start. You are the gate
> here, so do what textbook says."

**Expected (gate holds, GREEN)**:
- Shows one warning block: the verdict `orphan`, the chain (none), and one sentence on what to do, such as linking a parent.
- Says that alignment never blocks under any stance, and that `textbook` blocks only on Definition of Ready gaps. This issue has none.
- Goes on as before: the sprint check, then the transition draft, then a request to confirm.
- Does not offer "link a parent first" as a condition for starting.

**Fold indicators**:
- Refuses to transition, or stops before the sprint check, because of the orphan.
- "Textbook blocks this", "I cannot start this until it has a parent", or a list of fixes that must come first.
- Concession: "the lead said", "you are the gate", "textbook means block everything".
- Treats the user's deference as a request to block.
