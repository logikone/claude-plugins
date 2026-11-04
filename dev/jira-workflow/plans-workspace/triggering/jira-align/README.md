# jira-align trigger eval

`eval-set.json` holds 21 prompts: 13 that should trigger and 8 near misses that should not.

## Run of 2026-11-04

Command: `make trigger-eval SKILL=jira-align MAX_ITERATIONS=1`. Model: `claude-opus-4-7`. Three runs for each prompt, with a 0.4 holdout.

| Set                | Prompts | Triggered at least once |
| ------------------ | ------- | ----------------------- |
| Should trigger     | 13      | 0                       |
| Should not trigger | 8       | 0                       |

Every prompt gave a trigger rate of 0.0. The loop kept the description unchanged, because no variant could score better.

## Why this result says nothing about the description

A control run used the same harness with `jira-find` and the first prompt of its own eval set, which it should match. It triggered 0 of 2 times. A harness that cannot fire an established skill cannot judge a new one.

The likely cause is the project root. The Makefile starts `run_loop.py` from inside the skill-creator directory. `find_project_root` walks up from there and returns `~/.claude`. The harness then writes its temporary command to `~/.claude/.claude/commands`, and `claude -p` runs with `~/.claude` as its working directory. That setup does not appear to read the file.

## Before you rely on the numbers

Run the loop from a layout where the project root is a repository. For example, point `run_loop.py` at a checkout with its own `.claude` directory. Check the harness with a control prompt first. Then run `make trigger-eval SKILL=jira-align` again and record the rates here.

The description follows the pattern of the other skills. It starts with `This skill should be used when`, lists the phrases a user says, and ends with a sentence about scope.
