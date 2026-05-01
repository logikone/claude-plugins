Type: Bug
Project: WEBSVC
Summary: Search intermittently broken — needs reproduction details

Description:
## Summary
Search functionality is reportedly broken some of the time. The intermittent nature and lack of details mean this issue needs triage before it can be worked.

## Steps to Reproduce
1. [needs more info] — which search surface is affected (global search bar, in-page search, API endpoint)?
2. [needs more info] — what query or query pattern triggers the failure?
3. [needs more info] — frequency and timing (every Nth request, time of day, after specific actions)?

## Expected Behavior
Search returns relevant results consistently for valid queries, with no errors or empty states for known-good inputs.

## Actual Behavior
Search "is broken sometimes" per the reporter. Specific failure mode (timeout, empty results, error response, stale results, partial results) is not yet known.

## Environment
- Branch: jsmith/main
- Modified files: none (fresh checkout)
- Cluster / version / browser: [needs more info]

## Notes
This ticket was filed from a one-line report and is not yet actionable. Before moving to In Progress, the reporter should add:
- Concrete repro steps or a timestamped example request
- Affected search surface and query
- Any console/server logs or correlation IDs
- Whether the issue is user-scoped or fleet-wide

If the reporter cannot reproduce, consider converting this to a Task to instrument search with structured logging and revisit after data is collected.

Story Points: S
Epic: [needs linking]
Assignee: [unassigned]
