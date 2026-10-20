Type: Bug
Project: WEBSVC
Summary: Search feature intermittently broken — repro steps needed

Description:
## Summary
Search functionality is reportedly broken sometimes. The intermittent nature suggests a race condition, caching issue, or input-dependent failure mode, but the specific failure surface is not yet identified.

## Steps to Reproduce
1. [needs more info] — which search UI/endpoint is affected (e.g. global search bar, in-page filter, API `/search`)?
2. [needs more info] — what query or input triggers the failure?
3. [needs more info] — frequency / pattern (every N requests, only after idle, only for certain users)?

## Expected Behavior
Search returns relevant, ranked results for any valid query within the standard latency budget, every time.

## Actual Behavior
Search "is broken sometimes" — intermittent failure mode. [needs more info] on whether the failure presents as: no results, wrong results, error response, timeout, or UI hang.

## Environment
- Branch: jsmith/main
- Modified files: none (fresh checkout)
- Cluster / version: [needs more info]
- Browser / client: [needs more info]

## Notes
- Reporter prompt was a one-liner with no repro context; the first action on this ticket should be to gather concrete reproduction details (affected endpoint, sample query, timestamp of a failed request, request ID if available) before any code investigation.
- Once repro is captured, check recent changes to the search path and any upstream index/cache dependencies.
- If logs or a request ID become available, attach them here.

Story Points: S
Epic: [needs linking]
Assignee: [unassigned]
