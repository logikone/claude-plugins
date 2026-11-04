# Discovery

> **Draft.** Awaiting maintainer review.

## Use when

Use a Discovery when the main output is new knowledge, such as a research spike. A Discovery often comes before an Epic, an upgrade, or a plan.

## Do not use when

- The main output is working change. Use a Story or an Epic.
- The knowledge is already in hand. Write the plan instead.

## Scale and duration

A Discovery has a time box. Set the box before work starts, and stop at the box.

## Owner

The assignee investigates and writes the findings.

## Required content

State the question to answer, the time box, and what answer is good enough. The findings go in a comment, as the Ends when section says.

## Parent and children

A Discovery needs a parent when an Epic or Project for the work exists. A spike that comes before the Epic has no parent to use. A team lists Discovery in `hierarchy.intake_types` to allow that. A Discovery has no children.

## Ends when

The assignee posts a findings comment. Its first line states the disposition: feasible, not feasible, or already solved.

## Examples

- Check whether the export format can carry nested data.
- Compare two queue libraries for the event stream.

## Common mistakes

- Starting with no time box. The spike then grows into implementation.
- Closing without a findings comment. The knowledge then stays in one person's head.
- Burying the disposition below a long write-up. Put it on the first line.
