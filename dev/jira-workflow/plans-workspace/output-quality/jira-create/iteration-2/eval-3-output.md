Type: Bug
Project: WEBSVC
Summary: Search occasionally returns broken/incorrect results — repro needed

Description:
## Summary
Search functionality is intermittently broken. Reporter says "the search thing is broken sometimes" — exact surface, query patterns, and failure mode are not yet known.

## Steps to Reproduce
[needs more info — reporter described intermittent failures without specifics]

1. [needs more info: which search? site search, in-app search, API endpoint?]
2. [needs more info: example query that fails]
3. [needs more info: how often / under what conditions]

## Expected Behavior
Search returns relevant, correct results consistently for valid queries.

## Actual Behavior
Search is reported to fail intermittently ("sometimes"). Specific failure mode unknown — could be empty results, wrong results, timeouts, or errors. [needs more info]

## Environment
- Branch: jsmith/main
- Modified files: none (fresh checkout)
- Cluster/version: [needs more info]

## Notes
This ticket is a placeholder pending triage. Before work begins, capture from the reporter:
- Which search surface is affected
- A concrete failing query and timestamp
- Browser / client / API caller
- Whether the failure correlates with load, region, or specific data

Once repro is confirmed, update Steps to Reproduce and re-evaluate severity.

Story Points: S
Epic: [needs linking]
Assignee: [unassigned]
