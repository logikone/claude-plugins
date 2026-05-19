Type: Bug
Project: WEBSVC
Summary: Uploads >100MB to POST /api/upload return 502 instead of 413

Description:
## Summary
Files larger than 100MB POSTed to `/api/upload` return `502 Bad Gateway` with an empty body instead of `413 Payload Too Large` with size-limit guidance. The request handler hangs in `services/upload-api/chunked_handler.go:142` rather than rejecting the oversized payload.

## Steps to Reproduce
1. Prepare a file larger than the 100MB upload limit (e.g. `big.bin` at 150MB).
2. POST it to the upload endpoint:
   ```
   curl -F file=@big.bin https://api.example.com/api/upload
   ```
3. Observe the response status, body, and upload-api logs.

## Expected Behavior
Server returns `413 Payload Too Large` with a body that communicates the size limit (and any retry guidance) so the client can surface a clear error to the user.

## Actual Behavior
Server returns `502 Bad Gateway` with an empty body. Upload-api logs show a goroutine hang at `services/upload-api/chunked_handler.go:142` — no panic, no structured error.

## Environment
- Service: `services/upload-api`
- Branch: `jsmith/WEBSVC-1234-uploads-502`
- Affected: production, staging, dev
- Reproducible in dev cluster via `kubectl logs` (no panic, just hang)

## Notes
- Hang location: `services/upload-api/chunked_handler.go:142`.
- Recent investigation commit on branch: "investigate: 502 on >100MB uploads".
- Likely the chunked handler is not enforcing a max body size before reading, so the upstream times out and the gateway surfaces `502`. Fix should reject oversized requests early with `413` and a size-limit message.

Story Points: M
Epic: [needs linking]
Assignee: [unassigned]
