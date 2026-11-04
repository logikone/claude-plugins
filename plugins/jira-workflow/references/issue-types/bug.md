# Bug

> **Draft.** Awaiting maintainer review.

## Use when

Use a Bug when something that worked, or that a specification promised, does not behave as expected.

## Do not use when

- The behavior was never built. Use a Story.
- A live service is down or degraded now. Use an Incident.
- The defect is a security finding. Use a Vulnerability.

## Scale and duration

A Bug usually fits in one sprint. Its priority shows how urgent the fix is.

## Owner

The assignee fixes the Bug.

## Required content

Write the Bug in the Bug Report Format in `issue-templates.md`. It needs a summary, steps to reproduce, the expected behavior, the actual behavior, and the environment.

## Parent and children

A Bug needs a parent, normally the Epic of the feature it belongs to. A project that does not parent Bugs sets `require_epic_link` to false, and the alignment warnings stay silent there. A Bug has no children.

## Ends when

The fix ships, and someone verifies it against the steps to reproduce.

## Examples

- A saved filter resets after the page reloads.
- The order list shows a wrong total for refunded orders.

## Common mistakes

- Writing "it does not work" with no steps to reproduce. The assignee then has to guess.
- Filing a missing feature as a Bug. Missing features are Stories.
- Leaving the priority at its default for a defect that blocks users.
