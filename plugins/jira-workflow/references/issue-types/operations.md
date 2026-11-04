# Operations

> **Draft.** Awaiting maintainer review.

## Use when

Use Operations for an operational task that is repeatable toil, such as rotating a certificate or running a manual data cleanup.

## Do not use when

- The task adds user-visible value. Use a Story.
- A live service is down or degraded now. Use an Incident.
- Someone asks the team for help. Use a Support issue.

## Scale and duration

An Operations issue is usually small. The same task may come back. Treat repeat tasks as a signal to automate the work.

## Owner

The assignee does the task.

## Required content

State what to do, how to tell that it is done, and a link to the runbook if one exists.

## Parent and children

An Operations issue needs a parent. Toil that a Program or Epic aims to remove can attach there. A project that does not parent Operations issues sets `require_epic_link` to false, and the alignment warnings stay silent there. It has no children.

## Ends when

The task is done, and someone verifies the result.

## Examples

- Rotate the staging signing certificate.
- Delete export files older than the retention limit.

## Common mistakes

- Opening the same issue again and again. Automate the task, or make it an Epic.
- Labeling feature work as toil. Toil has no new value to a user.
- Leaving out the done condition. Nobody can then verify the task.
