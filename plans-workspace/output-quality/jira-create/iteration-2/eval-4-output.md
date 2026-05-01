Type: Bug
Project: WEBSVC
Summary: Uploads >100MB to POST /api/upload return 502 instead of 413

Description:
## Summary
Uploads larger than 100MB to `POST /api/upload` return `502 Bad Gateway` with an empty body instead of `413 Payload Too Large`. The request handler hangs in `services/upload-api/chunked_handler.go:142` with no panic logged, so the upstream proxy times out and surfaces a 502.

## Steps to Reproduce
1. Prepare a file larger than the 100MB upload limit (e.g. `dd if=/dev/zero of=big.bin bs=1M count=150`).
2. Run `curl -F file=@big.bin https://api.example.com/api/upload`.
3. Observe the response status, body, and `services/upload-api` logs.

## Expected Behavior
Server responds with `413 Payload Too Large` and a body that includes size-limit guidance (max size and, where applicable, retry guidance) so clients can fail fast and surface a useful error.

## Actual Behavior
Server responds with `502 Bad Gateway` and an empty body. The goroutine handling the request hangs at `services/upload-api/chunked_handler.go:142`; logs show no panic — only the hang — and the upstream proxy eventually times out the connection.

## Environment
- Service: `services/upload-api`
- File: `services/upload-api/chunked_handler.go` (line 142)
- Branch: `jsmith/WEBSVC-1234-uploads-502`
- Affected environments: production, staging, dev
- Reproducible in dev cluster via `kubectl logs`

## Notes
- No panic in logs — failure mode is a goroutine hang, not a crash, so the proxy returns 502 instead of the handler returning 413.
- Related commit on branch: `investigate: 502 on >100MB uploads`.
- Fix should enforce the size limit before chunked read blocks, and return `413` with size-limit guidance.

Story Points: S
Epic: [needs linking]
Assignee: [unassigned]
