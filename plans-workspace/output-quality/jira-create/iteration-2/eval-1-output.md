Type: Story
Project: WEBSVC
Summary: Rate-limit auth API token issuance to 100/min per source IP

Description:
As a platform operator,
I want token issuance on the auth API capped at 100 requests per minute per source IP,
so that abusive or runaway clients cannot exhaust auth capacity for legitimate users.

## Acceptance Criteria

1. Given a source IP that has issued fewer than 100 tokens in the current minute, when it requests another token, then the request succeeds normally.
2. Given a source IP that has already issued 100 tokens in the current minute, when it requests another token, then the API returns HTTP 429 with a `Retry-After` header indicating seconds until the window resets.
3. Given two distinct source IPs, when each issues tokens independently, then their counters do not interfere (limits are scoped per source IP).
4. Given the rate limiter middleware is wired into the token issuance route, when the service starts, then existing token issuance behavior (success path, error responses) is unchanged for traffic under the limit.

## Notes / Context

- Touches `services/auth-api/handlers.go` and `services/auth-api/routes.go`; existing WIP commits already sketch a middleware skeleton and a failing burst test.
- Source IP should be derived consistently with how the service already trusts proxy headers (verify against current handler code before implementing).
- 100/min is the initial cap; making the limit configurable is out of scope for this story — track separately if needed.

Story Points: M
Epic: [WEBSVC-50](WEBSVC-50)
Assignee: [unassigned]
