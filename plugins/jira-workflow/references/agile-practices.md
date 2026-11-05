# Agile / Scrum Best Practices

## Definition of Ready (DoR)

An issue is ready to enter a sprint only when ALL of the following are true:

- [ ] Description is non-empty and explains the problem or goal clearly
- [ ] Acceptance criteria (AC) are written and testable
- [ ] Story points are estimated (T-shirt or Fibonacci) — skipped when the
      scale for the issue's type is `none`
- [ ] Issue is linked to a parent Epic — skipped when `require_epic_link: false`
- [ ] Assignee is set
- [ ] Dependencies are identified and linked

All six items are part of DoR. The `jw-dor.sh` script auto-evaluates the first five. Check dependencies manually — automatic detection needs cross-issue link inspection, which is too costly at audit scale.

If a DoR item is missing, flag it. Offer to fix it before you pull the issue into a sprint.

### Configurable criteria

Two criteria describe how a team tracks work, not whether the work is
understood. Turn either off in `.jira-workflow.json`:

| Criterion    | Key                        | Off means                                              |
| ------------ | -------------------------- | ------------------------------------------------------ |
| Story points | `points_scale: none`       | Skip point validation for that issue type              |
| Epic link    | `require_epic_link: false` | Skip the epic-link criterion in every quality check    |

The stance and the DoR toggles resolve per project, and the point scale also
resolves per issue type. A repo tracking two projects can run `textbook` on one and
`pragmatic` on the other. See `settings.example.md`.

Many teams run a flat backlog with no epic layer. Others organize with
labels or components. On those projects the epic criterion can never pass.
Leaving it on produces a permanent gap report, so people learn to ignore
DoR output.

Neither key weakens the substantive criteria. Description, acceptance
criteria, and assignee have no off switch. `require_epic_link: false` does
**not** allow AC to live on a parent epic. AC must be present on the issue
under evaluation. See the `jira-start` rationalization table. Turning off
epic tracking describes how the team organizes the backlog. It does not
change what "ready" means.

### Criteria that do not apply to every issue type

Story points and the epic link are also skipped for **epic-tier** issues —
those whose `issuetype.hierarchyLevel` is greater than 0. Points live on the
children, and an epic has no parent epic to link to. This skip is structural,
not configurable: it holds regardless of `points_scale` and
`require_epic_link`.

The quality report omits a skipped criterion. It never reports a skipped
criterion as a pass, and the report's total does not count it.

## Definition of Done (DoD)

An issue is done only when ALL of the following are true:

- [ ] Implementation is complete and all AC are met
- [ ] Tests pass (unit + integration where applicable)
- [ ] Code has been reviewed and approved
- [ ] PR is merged to main
- [ ] Jira issue is transitioned to Done
- [ ] No known regressions introduced

## INVEST Criteria (for backlog grooming)

Good issues are:

- **I**ndependent — avoid blocking/blocked-by chains where possible
- **N**egotiable — scope can change; not a rigid contract
- **V**aluable — delivers value to the user or system
- **E**stimable — the team can assign story points with confidence
- **S**mall — completes within one sprint (an L, 5 points, or less); split an XL (8 points) or larger
- **T**estable — you can verify acceptance criteria objectively

## Sprint Hygiene

- **WIP limit**: no more than 2 in-progress issues per person at once
- **Sprint goal**: every sprint has one unifying goal
- **Capacity**: do not load a sprint above 85% of team velocity
- **Carryover**: roll unfinished issues back to backlog with a carryover label. Re-estimate before you re-add them to a sprint
- **Overloading**: flag the sprint if total points exceed (team_velocity × 0.85)

## Standup Format

Each update covers exactly three items. Keep each under 30 seconds.

1. **Yesterday**: What did you complete? Reference issue keys.
2. **Today**: What will you work on? Reference issue keys.
3. **Blockers**: What is blocking you? Be specific.

Do not use standup to solve problems. Surface blockers only. Resolve them in separate conversations.

## Velocity

- Velocity = sum of story points completed (reached Done) in a sprint
- Use a rolling 3-sprint average for capacity planning
- Count only issues that fully met DoD. Partial credit skews planning

## Retrospective Signals (for sprint review skill)

Flag these patterns automatically:

- More than 2 issues carried over → capacity overloaded or stories too large
- Velocity dropped more than 20% from the 3-sprint average → investigate blockers
- Issues moved backward (Done → In Progress) → DoD not enforced
- Issues with no commits in the sprint → the team may have pulled them in prematurely
