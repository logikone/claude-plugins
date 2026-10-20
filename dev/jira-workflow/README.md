# jira-workflow development files

This directory holds the test plans and eval data for the jira-workflow plugin.
It sits outside `plugins/jira-workflow/` so that a plugin install does not
download it.

- `plans/` holds the layered testing plans.
- `plans-workspace/` holds the eval sets, the discipline scenarios, and the
  recorded runs.

`make trigger-eval` and `make discipline-test` read from here. See the
`Makefile` at the repository root.
