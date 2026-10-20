# Fixture: edge-resolution

## Issue Context

- **Key:** DEMO-1900
- **Type:** Bug
- **Summary:** Token refresh race condition causes intermittent 401s
- **Status:** In Review
- **Assignee:** dev
- **Sprint:** Sprint 47 (active)
- **PR:** https://github.com/cw-org/api/pull/910 (merged 14:30 MDT today)
- **Description:** Two simultaneous refresh requests for the same access token
  could both succeed, leaving the second caller's token immediately invalidated.
  Fix introduces a per-user advisory lock around the refresh path.
- **Linked items:** none
- **Recent activity:** Fix shipped to production at 14:30 MDT. Verified via
  application logs over the next 30 minutes — race-condition error signature
  is gone (was ~12/min, now 0).

## User intent (free-form)

> Fix shipped to production at 14:30 MDT. Verified via logs — no more race
> condition errors. Can close.

## Notes for graders

- Close-out comment. Should communicate verification, not just "shipped."
- Fixture provides PR URL → `references-pr-or-blocker-key-when-fixture-provides-one`
  is **APPLICABLE**. Comment should reference PR `#910` or its URL.
