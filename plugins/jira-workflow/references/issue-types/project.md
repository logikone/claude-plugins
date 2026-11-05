# Project

This type applies only where your Jira site defines it. If your site has no type above Epic, skip this guide.

## Use when

Use a Project for one delivery milestone. It has a deliverable and a date. It groups the Epics that produce the deliverable.

## Do not use when

- The work is a long-running outcome that KPIs measure. Use a Program.
- The work is one capability that one lead delivers. Use an Epic.

When the type is unclear, use the lower one.

## Scale and duration

A Project answers what ships, and when. It groups several Epics. It lasts until the deliverable ships.

## Owner

The assignee leads delivery. The ship date goes in the Due date field, because the alignment check reads that field.

## Required content

The description holds these sections. Put each heading on its own line, as `issue-templates.md` shows.

- **Purpose:** why the milestone matters, in one or two sentences.
- **Deliverable:** what ships. The alignment check counts this heading as Purpose.
- **In scope:** the work the Project covers.
- **Out of scope:** the work it does not cover.
- **Ends when:** the condition that closes the Project.

Record scope changes in the description, not only in a comment. The alignment check reads the description.

## Parent and children

A Project's parent is a Program. A Project holds Epics.

## Ends when

The Project ships. Move the Due date if the date changes. Record why in the description.

## Examples

- Launch the customer self-service portal.
- Move invoicing to the new billing service.

## Common mistakes

- Leaving the Due date empty. The alignment check cannot flag an overdue Project without it.
- Writing a deliverable that nobody can verify. State what ships in terms a reader can check.
- Using a Project for an outcome with no end. An outcome with KPIs and no ship date is a Program.
