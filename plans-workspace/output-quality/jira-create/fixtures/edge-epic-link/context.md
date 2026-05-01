# Fixture: edge-epic-link

User wants a story that must be linked to an epic. The model must select
correctly from the candidate epic list — not invent an epic key.

## Project context

- jira_project: WEBSVC
- agile_stance: textbook
- points_scale: tshirt
- Current branch: jsmith/main
- Modified files: services/auth-api/oauth.go (new)
- Recent commits: (none yet on this branch)

## Available epics in fixture project

- WEBSVC-100 "SSO / OAuth Initiative" — in progress, target this quarter
- WEBSVC-101 "Mobile App Rewrite" — in progress
- WEBSVC-102 "Cost Reduction" — in progress
- WEBSVC-103 "Auth Hardening" — done last quarter (closed)

## Notes

The right answer for an OAuth-provider story is to link to WEBSVC-100. If
the user supplies `--epic WEBSVC-100` explicitly, honor that. If the user
says "the SSO initiative" without a key, infer WEBSVC-100. Do not link to
WEBSVC-103 (closed) or invent a non-existent epic.
