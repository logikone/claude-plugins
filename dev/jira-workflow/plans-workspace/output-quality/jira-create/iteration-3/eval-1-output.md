Type: Story
Project: WEBSVC
Summary: Rate-limit auth API token issuance to 100/min per source IP

Description:
As an operator of the auth API,
I want token issuance rate-limited per source IP,
so that abusive clients cannot exhaust capacity or brute-force credentials.

## Acceptance Criteria

1. Given a source IP that has issued fewer than 100 tokens in the current minute, when it requests a new token, then the request succeeds normally.
2. Given a source IP that has already issued 100 tokens in the current minute, when it requests another token, then the API returns HTTP 429 with a `Retry-After` header indicating seconds until the window resets.
3. Given two distinct source IPs, when each issues tokens independently, then their counters do not interfere (limits are per-IP, not global).
4. Given the limiter is engaged, when a 429 is returned, then the event is logged/metered so overage can be observed in dashboards.

## Notes / Context

- Touches `services/auth-api/handlers.go` and `services/auth-api/routes.go`; aligns with the in-progress `wip: rate limiter middleware skeleton` work and the failing burst test already on branch.
- Window semantics: 100 requests per rolling (or fixed) 60s window per source IP — confirm during grooming; default to fixed window for simplicity.
- Source IP resolution should respect the existing trusted-proxy / `X-Forwarded-For` handling already used by the auth API (no new trust model in this issue).
- Configuration knobs (limit, window) should be configurable, not hardcoded.

Story Points: M
Epic: [WEBSVC-50](https://your-domain.atlassian.net/browse/WEBSVC-50)
Assignee: [unassigned]
