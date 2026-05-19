# Fixture: base

Clear, well-scoped story prompts with enough context that the model does not
need to invent acceptance criteria from thin air.

## Project context

- jira_project: WEBSVC
- agile_stance: textbook (DoR/DoD enforced)
- points_scale: tshirt
- Current branch: jsmith/main (no project key)
- Modified files: services/auth-api/handlers.go, services/auth-api/routes.go
- Recent commits:
  - "wip: rate limiter middleware skeleton"
  - "test: failing test for token issuance burst"

## Available epics in fixture project

- WEBSVC-50  "Auth Hardening" (in progress)
- WEBSVC-77  "API Quality" (in progress)

## Notes

The base fixture exercises the happy-path story flow. The model has clear
intent, can compute reasonable AC, and should pick a sensible epic if it
chooses to (not required, but if linked it should be one of the listed epics).
