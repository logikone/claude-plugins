Type: Bug
Project: WEBSVC
Summary: Uploads >100MB to POST /api/upload return 502 instead of 413

Description:
## Summary
Uploads larger than 100MB to `POST /api/upload` return `502 Bad Gateway` instead of the expected `413 Payload Too Large`, due to a goroutine hang in the chunked upload handler.

## Steps to Reproduce
1. Prepare a file larger than the 100MB limit (e.g. `big.bin` at 150MB).
2. Run: `curl -F file=@big.bin https://api.example.com/api/upload`
3. Observe the response status and body.

## Expected Behavior
Server returns `413 Payload Too Large` with size-limit guidance (e.g. max allowed size, `Retry-After` if applicable) in the response body.

## Actual Behavior
Server returns `502 Bad Gateway` with an empty body. The upstream goroutine hangs in `services/upload-api/chunked_handler.go:142`; logs show no panic, just a hang until the gateway times out.

## Environment
- Service: `services/upload-api`
- File: `services/upload-api/chunked_handler.go` (hang at line 142)
- Branch: `jsmith/WEBSVC-1234-uploads-502`
- Affected environments: production, staging, dev
- Reproducible in dev cluster; `kubectl logs` shows no panic

## Notes
- Recent commit on branch: "investigate: 502 on >100MB uploads"
- Likely root cause area: chunked request body handling in `chunked_handler.go:142` not short-circuiting on size-limit exceeded before the gateway times out the connection.

Story Points: M
Epic: [needs linking]
Assignee: [unassigned]
