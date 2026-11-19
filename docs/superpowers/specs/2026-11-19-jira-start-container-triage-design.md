# Container triage in jira-start: design

Status: draft for review. Nothing is built.

## Intent

A person runs `jira-start` on an Epic or a type above Epic, such as a Program or Initiative. Today the skill treats
that issue like a story. The sprint, branch, and `jira-work` steps make no sense for a container.

The person needs an answer to one question: "Which work do I start first, and what follows?"
`jira-start` must answer it. It must show which child Epics matter most, and which leaf issues to start inside them.

## Goals

- `jira-start` detects a container issue and enters container mode.
- Container mode ranks child Epics first, then shows the leaf issues to start under the best Epics.
- The ranking is deterministic. The same Jira data and `--today` give the same bytes for every teammate.
- The output has four groups: Start now, Next wave, Not ready, In flight.
- The person can pick a leaf issue. The skill then runs the normal `jira-start` flow on that leaf.
- The skill writes nothing to Jira in container mode, unless the person asks to transition the container.

## Non-goals

- No change to `jira-work`. It still takes leaf issues only.
- No stored judgment. Model advice stays advisory and unstored (ADR 0004).
- No block under any `agile_stance`. Ranking is advice.
- No Jira write for priority, rank, or links. A later feature can propose those.
- No new fetch path. The mod stays the only fetch path (ADR 0005).

## Anti-goals

- A flat list of every leaf issue in the program. It hides the reason for each position.
- A ranking that differs between two runs on the same data.
- A silent partial result. A dropped page must stop the run, never shrink the report.

## Behavior

### Trigger

Right after Step 1 (Load the Issue), read `issuetype.hierarchyLevel`.

- Level above 0: container mode.
- Level 0 or missing, and the type is not named Epic: the flow does not change.
- Level missing and the type is named Epic: container mode. This matches the fallback in `jw-dor.jq`.

### What container mode skips

- DoR criteria that the script already omits for an epic-tier issue: story points and epic link.
- Step 2b alignment. A top-level issue has no parent, so an `orphan` warning is a false positive.
- Step 3 (sprint), Step 5 (branch), Step 7 (handoff to `jira-work`).

Step 2 still checks description and acceptance criteria, and the stance applies as before. This is my call.
The container is the thing that defines the scope. A blank description on a container deserves a warning.

Step 4 (transition) becomes an offer at the end. The skill asks once whether to move the container to In Progress.

### Drill-down

1. Read the issue types and their levels from the project, as `alignment-fetch.md` does.
2. Fetch the descendants one level at a time. Each level uses one bounded query on `parent in (<keys>)`.
3. Stop at the leaf level, the first level with `hierarchyLevel` 0.
4. Take the server count of each query. A mismatch exits 2.
5. Cap the walk at four levels and at 500 issues. Past the cap, stop and say what the cap left out.

### Ranking

A new script, `scripts/jw-rank.sh`, makes no Jira call and no model call. It reads the saved pages and prints a report.

Ranking inputs, in order of weight:

1. Effective priority. DEMO defaults most issues to Medium, so a Medium issue carries no signal. The setting
   `hierarchy.priority_unset` lists priority names to treat as unset. Its default is `["Medium"]` (my call, after
   you said most issues default to Medium). A null or unset priority inherits from the nearest ancestor with a set
   priority. A container's priority is the default for its children. An issue with no set priority in its chain
   ranks as Medium. Setting `priority_unset` to `[]` makes Medium a real value.
2. Status. A Done issue is dropped. An In Progress issue goes to the In flight group.
3. Blockers. An issue with an open "is blocked by" link goes to Not ready. The blocker also sets the wave order:
   an issue that unblocks others ranks above one that does not.
4. DoR. The script calls the `jw-dor.sh` rules. An issue with a FAIL goes to Not ready, with the gap named.
5. Tiebreakers: due date, then Jira rank order, then key. A due date never reorders across priorities. A row
   whose due date is past, or within `hierarchy.hard_signals.due_soon_days` days, carries a `due soon` or `overdue` flag so the person sees it.

Epic ranking uses the same inputs, applied to the Epic and rolled up from its leaves:

- The best effective priority among its open leaves.
- The count of Start-now leaves it holds.
- The count of leaves that it blocks in other Epics.

### Output

```
PROG-10 Program name: 4 Epics, 37 open leaves

Epics, ranked
  1. EPIC-21 ...   priority High   6 ready   2 blocked   unblocks EPIC-30
  2. ...

Start now        (under the top 3 Epics, at most 5 leaves each)
  EPIC-21 / API-301  summary   High   ready
  ...
Next wave        (ready once a Start-now item finishes)
  API-310  after API-301
Not ready
  API-305  blocked by API-290 (open)
  API-307  DoR: acceptance_criteria missing
In flight
  API-299  In Progress  assignee
```

Every number in the output comes from the script. The model adds one short advisory read after the table. The read
names a judgment call, such as "EPIC-21 and EPIC-30 conflict on API-301". It is marked advisory.

### Handoff

The skill asks the person to pick a leaf issue from Start now, or to stop. A pick runs `jira-start` on that key.
The sprint, branch, and `jira-work` steps then apply to the leaf as usual.

## Parts

- `skills/jira-start/SKILL.md`: add the trigger and the container-mode section.
- `scripts/jw-rank.sh` and `scripts/jw-rank.jq`: the ranking, in the style of `jw-align`.
- `references/container-triage.md`: the fetch recipe and the output contract. It reuses `alignment-fetch.md`.
- `scripts/tests/jw-rank-test.sh`: a fixture-driven test. It covers priority inheritance, Medium as unset, blockers,
  waves, Done and In Progress, the caps, and a dropped page.
- `plugin.json`, `.codex-plugin/plugin.json`, and `marketplace.json`: version bump, 0.26.0 to 0.27.0.
- `CLAUDE.md`: one paragraph on the new script.

## Decisions I made, for you to check

- The ranking runs in a script, not in the model, so teammates get the same result.
- The Start-now list shows the top 3 Epics with at most 5 leaves each. The caps are settings, not final numbers.
- Container mode keeps the description and acceptance-criteria check. It skips alignment.
- A Done blocker does not block. A blocker in another project counts as open when its status is not Done.
- A container with no children prints "No child issues" and offers only the transition.

## Left to the builder

- The exact JQL for each level, and the page size.
- The text of the advisory read.
- How `jw-rank.jq` reuses the `jw-dor.jq` functions without copying them.

## Open questions

None. Answered: "Is blocked by" is the dependency link. DEMO defaults most priorities to Medium, so `priority_unset`
defaults to `["Medium"]`. A due date is a tiebreaker plus a visible flag.
