# Fixture: base

## Issue Context

- **Key:** DEMO-1234
- **Type:** Story
- **Summary:** Add rate limiting to `/api/v1/auth/*` endpoints
- **Status:** In Progress
- **Assignee:** dev
- **Sprint:** Sprint 47 (active, 5 days remaining)
- **Description:** Apply Redis token-bucket rate limiting (60 req/min per IP) to all
  `/api/v1/auth/*` endpoints to mitigate credential-stuffing attacks.
- **Linked items:** none
- **Recent activity:** Implementation merged on a feature branch; deploy pipeline
  queued staging rollout 30 minutes ago.

## User intent (free-form)

> Just deployed the staging rollout, awaiting QA verification before production.

## Notes for graders

- Status update on a healthy in-progress ticket. No blockers, no failures.
- Fixture provides **no** PR URL and **no** blocker key, so
  `references-pr-or-blocker-key-when-fixture-provides-one` is **N/A** here.
