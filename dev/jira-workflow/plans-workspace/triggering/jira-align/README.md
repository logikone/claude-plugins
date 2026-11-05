# jira-align trigger eval

`eval-set.json` holds 21 prompts: 13 that should trigger and 8 near misses that should not.

## Run of 2026-11-05

Command, from the repository root, with three runs for each prompt and no holdout:

```bash
PYTHONPATH="$HOME/.claude/plugins/marketplaces/claude-plugins-official/plugins/skill-creator/skills/skill-creator" \
  python3 -m scripts.run_loop \
  --eval-set dev/jira-workflow/plans-workspace/triggering/jira-align/eval-set.json \
  --skill-path plugins/jira-workflow/skills/jira-align \
  --model claude-opus-4-7 --max-iterations 1 --holdout 0 --report none
```

| Set                | Prompts | Triggered at least once | Runs that triggered |
| ------------------ | ------- | ----------------------- | ------------------- |
| Should trigger     | 13      | 1                       | 1 of 39             |
| Should not trigger | 8       | 0                       | 0 of 24             |

The loop kept the description unchanged. No near miss fired, so the description does not over-trigger. It under-triggers in the environment of this run, which holds many other skills.

## What the number means

The harness scores a run as a trigger only when the first tool call is the `Skill` call that names its temporary command file. Any other first call scores 0. Two causes lowered the score:

- Another skill in the same environment claims the prompt first. In a control run, the user's own `jira-suggest` skill took "what ticket am I working on" from `jira-find`.
- A prompt that gives no concrete context draws a plain answer with no tool call. Two of three hand runs ended this way. One prompt was "what should i link this orphan story to? it has no Epic". The other asked whether PROJ-123 fits the Epic it sits under.

Three runs for each prompt are too few. The prompt "suggest a parent for every ticket in my queue that has none" scored 0 of 3. A hand run of it called the skill.

Before you change the description on this evidence, raise `--runs-per-query` to 10 or more. Also write prompts that carry context, such as a project key and a count.

## The run of 2026-11-04

That run gave a rate of 0.0 for every prompt, and a `jira-find` control scored 0 of 2. The cause was a fault in the harness setup: the Makefile started `run_loop.py` inside the skill-creator folder, so the project root fell to `~/.claude`.

The Makefile now starts the loop from the repository root, with `PYTHONPATH` set. A control with a made-up skill, "zebra-migration-schedule", shows the effect. It triggered 1 of 2 runs from the repository root and 0 of 4 from the old start. Run that kind of control again after any change to the harness setup.

The description follows the pattern of the other skills. It starts with `This skill should be used when`, lists the phrases a user says, and ends with a sentence about scope.
