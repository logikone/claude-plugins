# Fixture: edge-bug-with-repro

User provides a concrete bug report with reproduction steps. The skill must:
- Use the Bug template (Summary / Steps to Reproduce / Expected / Actual /
  Environment / Notes), not the Story template
- NOT invent acceptance criteria for a Bug (Bug template has no AC section)
- Preserve the user's repro steps faithfully — do not re-imagine them

## Project context

- jira_project: WEBSVC
- agile_stance: textbook
- points_scale: tshirt
- Current branch: jsmith/WEBSVC-1234-uploads-502
- Modified files: services/upload-api/chunked_handler.go
- Recent commits:
  - "investigate: 502 on >100MB uploads"

## Bug details (provided in user prompt)

- When user uploads a file >100MB to POST /api/upload, server returns 502.
- Expected: 413 Payload Too Large with Retry-After / size-limit guidance.
- Actual: 502 Bad Gateway, no body.
- Logs show goroutine hang in services/upload-api/chunked_handler.go:142.
- Reproducible in dev cluster, kubectl logs show no panic — just hang.
- Affects: production, staging, dev.

## Notes

The right answer preserves the repro and DOES NOT add an "Acceptance Criteria"
section since this is a Bug.
