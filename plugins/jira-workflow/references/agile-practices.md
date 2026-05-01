# Agile / Scrum Best Practices

## Definition of Ready (DoR)

An issue is ready to enter a sprint only when ALL of the following are true:

- [ ] Description is non-empty and explains the problem or goal clearly
- [ ] Acceptance criteria (AC) are written and testable
- [ ] Story points are estimated (T-shirt or Fibonacci)
- [ ] Issue is linked to a parent Epic
- [ ] Assignee is set
- [ ] Dependencies are identified and linked

All six are part of DoR; the first five are auto-evaluable by the jira-quality-checker agent. Dependencies is verified manually because reliable detection requires cross-issue link inspection that is expensive at audit scale.

If any DoR item is missing, flag it and offer to fix it before pulling the issue into a sprint.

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

- **I**ndependent — can be developed without blocking/blocked-by chains where avoidable
- **N**egotiable — scope can be refined; not a rigid contract
- **V**aluable — delivers value to the user or system
- **E**stimable — team can assign story points with reasonable confidence
- **S**mall — completable within one sprint (≤ L/8 points); split if larger
- **T**estable — acceptance criteria can be verified objectively

## Sprint Hygiene

- **WIP limit**: Aim for no more than 2 in-progress issues per person at once
- **Sprint goal**: Every sprint should have a single unifying goal
- **Capacity**: Don't load a sprint above 80% of team velocity
- **Carryover**: Issues not completed roll back to backlog with a carryover label; don't silently re-add to next sprint without re-estimating
- **Overloading**: Flag if total sprint points exceed (team_velocity × 0.85)

## Standup Format

Each update covers exactly three items — keep each under 30 seconds:

1. **Yesterday**: What did you complete? Reference issue keys.
2. **Today**: What will you work on? Reference issue keys.
3. **Blockers**: Anything preventing progress? Be specific.

Do NOT use standup to problem-solve. Surface blockers only; resolve them in separate conversations.

## Velocity

- Velocity = sum of story points completed (reached Done) in a sprint
- Use rolling 3-sprint average for capacity planning
- Count only issues that fully met DoD; partial credit skews planning

## Retrospective Signals (for sprint review skill)

Flag these patterns automatically:

- More than 2 issues carried over → capacity overloaded or stories too large
- Velocity dropped >20% from 3-sprint average → investigate blockers
- Issues transitioned backward (Done → In Progress) → DoD not enforced
- Issues with no commits in sprint → may have been pulled in prematurely
