# Program

This type applies only where your Jira site defines it. If your site has no type above Project, skip this guide.

## Use when

Use a Program for a long-running outcome that KPIs measure. It groups the Projects that deliver the outcome.

## Do not use when

- The work ships one deliverable on one date. Use a Project.
- The work needs a go/no-go decision about whether to invest at all. Use a Strategic Initiative.

When the type is unclear, use the lower one.

## Scale and duration

A Program answers which long-running outcome we pursue. It groups Projects that depend on each other. It lasts until the Program meets its KPI target or the outcome stops mattering.

## Owner

The assignee owns the Program and answers for its KPIs.

## Required content

The description holds five sections. Put each heading on its own line, as `issue-templates.md` shows.

- **Purpose:** the outcome the Program pursues, in one or two sentences.
- **KPIs:** each KPI with its target.
- **In scope:** the work the Program covers.
- **Out of scope:** the work it does not cover.
- **Decisions:** the key decisions, who made them, and when.

Record scope changes in the description, not only in a comment. The alignment check reads the description.

## Parent and children

A Program's parent is a Strategic Initiative. A Program holds Projects.

If your site defines Strategic Initiatives and your team does not use them, set `hierarchy.anchor_type` to Program. A Program then needs no parent. Where the site defines none, the default anchor is already the highest type.

## Ends when

The Program meets its KPI target, or the outcome stops mattering. Record which one happened under Decisions, then close the issue.

## Examples

- Raise first-month customer retention.
- Improve checkout reliability.

## Common mistakes

- Using it for one deliverable. A deliverable with a date is a Project.
- Listing KPIs with no target. A KPI without a target cannot show that the Program has ended.
- Leaving a finished Program open. Its Projects then look as if they still serve an active outcome.
