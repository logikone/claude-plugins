# Story Point Scale

## Active Scale: T-Shirt Sizes

| T-Shirt | Fibonacci equivalent | Rough effort |
|---------|---------------------|--------------|
| XS      | 1                   | < 1 hour; trivial change, single file |
| S       | 2                   | Half a day; well-understood, limited surface area |
| M       | 3                   | 1 day; moderate complexity, a few moving parts |
| L       | 5                   | 2–3 days; significant work, multiple components |
| XL      | 8                   | Full sprint; consider splitting |
| XXL     | 13+                 | Too large — must be split before entering sprint |

## Estimation Guidelines

- Estimate **complexity and uncertainty**, not calendar time
- Compare to reference stories (anchor points), not to hours
- If two engineers disagree by more than one size, discuss before deciding
- XXL issues must be split into smaller stories before sprint planning
- Spike tasks (research/investigation) are capped at S or M; outcome is a follow-up story

## When to Re-estimate

Re-estimate during grooming if:
- Scope has materially changed since last estimate
- New technical information has surfaced
- The issue has been in the backlog for > 2 sprints without being worked

## Configurable Scale

The active scale is set via `points_scale` in `.jira-workflow.json`
(or `.jira-workflow.local.json` for per-developer override).
Accepted values: `tshirt` | `fibonacci` | `linear` | `none`

When `points_scale: none`, skip point validation entirely in all quality checks.
