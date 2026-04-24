# Jira Workflow Plugin Settings
#
# Copy this file to .claude/jira-workflow.local.json and fill in your values.
# This file is gitignored — settings are personal and not committed.

## Jira Project
jira_project: MYPROJ

## Agile Stance
# textbook   - enforce DoR/DoD/INVEST; warn on deviations
# pragmatic  - suggest best practices; never block (default)
# structural - enforce issue format and quality only; relaxed about process
agile_stance: pragmatic

## Story Point Scale
# tshirt    - XS / S / M / L / XL (default)
# fibonacci - 1 / 2 / 3 / 5 / 8 / 13
# linear    - 1 / 2 / 3 / 4 / 5
# none      - skip point validation entirely
points_scale: tshirt

## Sprint Auto-Add
# false - warn and ask before adding an issue to the active sprint (default)
# true  - silently add the issue to the active sprint when starting work
sprint_auto_add: false
