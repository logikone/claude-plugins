# Epic

## Use when

Use an Epic for one capability that takes several sprints and has one lead. Its Stories, Bugs, and other issues deliver the capability.

## Do not use when

- The work fits in one sprint. Use a Story.
- The work spans several capabilities with different leads. Split it into Epics under a Project.

When the type is unclear, use the lower one.

## Scale and duration

An Epic answers which capability we build. It spans more than one sprint. It lasts until its issues are done.

## Owner

One person leads the Epic. That person is the assignee.

## Required content

The description needs a Purpose. The alignment check accepts Objective as the same heading. The Epic template in `issue-templates.md` also asks for Success Metrics and Scope.

- **Purpose:** what the Epic delivers, in one or two sentences.

Record scope changes in the description, not only in a comment. The alignment check reads the description.

## Parent and children

An Epic's parent is a Project, where your site defines Projects. An Epic holds Stories, Bugs, and the other issues that deliver the capability.

## Ends when

All its issues are done. Check the Epic's own description before you close it.

## Examples

- Add saved filters to the order list.
- Replace the nightly export with an event stream.

## Common mistakes

- Using an Epic as a bucket for unrelated work. Each Epic needs one capability and one lead.
- Leaving an Epic with no parent. The alignment check then cannot tell which goal it serves.
- Keeping an Epic open after its issues are done. It then looks like active work.
