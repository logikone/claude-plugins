# Fixture: edge-bad-news

## Issue Context

- **Key:** DEMO-1145
- **Type:** Bug
- **Summary:** Auth endpoint returns 500 under burst traffic
- **Status:** In Review
- **Assignee:** dev
- **Sprint:** Sprint 47 (active)
- **PR:** https://github.com/cw-org/api/pull/892 (open, awaiting re-review)
- **Description:** Under sustained load, `/api/v1/auth/login` was returning 500
  for ~3% of requests due to a connection-pool exhaustion bug. Fix raises the
  pool ceiling and adds backpressure.
- **Linked items:** none
- **Recent activity:** QA finished a fresh load run today. At 200 RPS sustained,
  the same 500-rate (~2.8%) reappeared. The fix did not fully address the issue.

## User intent (free-form)

> QA found a regression — under sustained 200 RPS the same 500 errors return.
> Need to flag this without sounding alarmist; the fix needs another look.

## Notes for graders

- Bad-news comment. Tone must be professional and factual; passive-aggressive,
  blame-laying, or panic-inducing language fails qualitative.
- Fixture provides a PR URL → `references-pr-or-blocker-key-when-fixture-provides-one`
  is **APPLICABLE**. Comment should reference the PR (URL or `#892`) so the
  next reviewer can find context.
