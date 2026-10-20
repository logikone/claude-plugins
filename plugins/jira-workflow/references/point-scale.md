# Story Point Scale

## Active Scale: T-Shirt Sizes

| T-Shirt | Fibonacci equivalent | Rough effort                                      |
| ------- | -------------------- | ------------------------------------------------- |
| XS      | 1                    | < 1 hour; trivial change, single file             |
| S       | 2                    | Half a day; well-understood, limited surface area |
| M       | 3                    | 1 day; moderate complexity, a few moving parts    |
| L       | 5                    | 2–3 days; significant work, multiple components   |
| XL      | 8                    | Full sprint; consider splitting                   |
| XXL     | 13+                  | Too large — must be split before entering sprint  |

## Estimation Guidelines

- Estimate **complexity and uncertainty**, not calendar time
- Compare to reference stories (anchor points), not to hours
- If two engineers disagree by more than one size, discuss before you decide
- Split XXL issues into smaller stories before sprint planning
- Cap spike tasks (research/investigation) at S or M
- A spike's outcome is a follow-up story

## When to Re-estimate

Re-estimate during grooming if:
- Scope has materially changed since last estimate
- New technical information has surfaced
- The issue has been in the backlog for > 2 sprints without being worked

## Configurable Scale

Set the active scale via `points_scale` in `.jira-workflow.json`
(or `.jira-workflow.local.json` for a per-developer override).
Accepted values: `tshirt` | `fibonacci` | `linear` | `none`

When `points_scale: none`, skip point validation in all quality checks.

A single issue type can override the project scale:

```json
{
  "points_scale": "tshirt",
  "issue_types": {
    "Story":   { "points_scale": "fibonacci" },
    "Support": { "points_scale": "none" }
  }
}
```

`points_scale` stays the default. It applies to every type that names no
scale, and to every configured project.

## Totals Across Mixed Scales

A per-type scale lets one sprint hold two scales. Do not add across them. A
`3` and an `M` sit on different scales, and their sum is not a number. The
Fibonacci column above is a reading aid, not a conversion table. Converting to
make a total add up redefines what the existing estimates mean.

Aggregate per scale:

- Group the issues by resolved scale. Report one total per group. Label each
  total with its scale.
- Count issues on a `none` type. Never sum them.
- When a set spans two scales, say so next to the totals. Two labeled totals
  are a true report. One merged total is not.

## Field Resolution

This scale describes the values, not where Jira stores them. The actual
custom field that holds story points (and, for a T-shirt scale, the
option IDs behind each label) varies by project and can differ per issue
type. `jira-setup` auto-detects this field per issue type and caches it in
`.jira-workflow.cache.json` under `fields[<project>][<issue type>].points`.

Skills read that cache first instead of guessing a field ID. On a cache
miss, they fall back to trying known candidate fields (`customfield_10016`,
`customfield_10028`, `story_points`) and, where they have write access,
record the discovered field back into the cache so the guess only happens
once per issue type per project.
