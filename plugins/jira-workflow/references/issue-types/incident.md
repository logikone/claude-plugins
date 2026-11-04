# Incident

> **Draft.** Awaiting maintainer review.

## Use when

Use an Incident when a service is down or degraded now, and users feel the effect.

## Do not use when

- The defect has no current effect on users. Use a Bug.
- The finding is a security weakness. Use a Vulnerability.
- Someone asks for help or information. Use a Support issue.

## Scale and duration

An Incident lasts until service returns. Follow-up work goes into separate issues.

## Owner

The assignee leads the response.

## Required content

State the effect on users, the start time, the current status, and who responds. Update the status as it changes.

## Parent and children

Incident is an intake type by default. It needs no parent. Link the follow-up Stories and Bugs to it. An Incident is also a hard-signal type by default, so the alignment report lists it before other work.

## Ends when

Service is restored, and the follow-up work has its own issues.

## Examples

- The order list returns errors for every user.
- Exports fail for all accounts after a deploy.

## Common mistakes

- Keeping an Incident open to track follow-up work. Open separate issues instead.
- Leaving out the effect on users. Responders then cannot judge the urgency.
- Filing a live outage as a Bug. A Bug does not get the same urgency.
