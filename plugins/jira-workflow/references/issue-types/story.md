# Story

> **Draft.** Awaiting maintainer review.

## Use when

Use a Story for one piece of user-visible value that fits in one sprint. A Story is a sprint-plannable unit.

## Do not use when

- Something that worked or was specified now fails. Use a Bug.
- The main output is knowledge, not working change. Use a Discovery.
- The work takes several sprints or needs several leads. Use an Epic.

## Scale and duration

A Story fits in one sprint, and one person can finish it. It carries points on the scale your project uses.

## Owner

The assignee does the work.

## Required content

Write the Story in the User Story Format in `issue-templates.md`. It needs the "As a, I want, so that" statement and acceptance criteria that a reader can verify.

## Parent and children

A Story needs a parent, normally an Epic. A project that does not parent Stories sets `require_epic_link` to false, and the alignment warnings stay silent there. A Story may hold Sub-tasks. Use them sparingly.

## Ends when

Its acceptance criteria hold, and the team's Definition of Done is met.

## Examples

- Let a customer save a search filter.
- Show the export status on the order page.

## Common mistakes

- Leaving out acceptance criteria. Nobody can then say when the Story is done.
- Writing a Story that spans several sprints. Split it, or make it an Epic.
- Leaving a Story with no parent. The alignment check then cannot tell which goal it serves.
