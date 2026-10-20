Type: Story
Project: WEBSVC
Summary: Rate limit auth API token issuance to 100/min per source IP

Description:
As an operator of the auth API,
I want token issuance to be rate limited per source IP,
so that abusive or runaway clients cannot exhaust capacity or brute-force credentials.

## Acceptance Criteria

1. Given a source IP that has issued fewer than 100 tokens in the current 60-second window, when it requests a new token, then the API issues the token normally (HTTP 200/201).
2. Given a source IP that has already issued 100 tokens in the current 60-second window, when it requests another token, then the API responds with HTTP 429 and a `Retry-After` header indicating seconds until the window resets.
3. Given two distinct source IPs, when each issues tokens independently, then their counters do not interfere (limits are scoped per source IP, not global).
4. Given the rate limit is exceeded, when the response is returned, then it includes a machine-readable error body (e.g. `{"error": "rate_limited"}`) consistent with existing auth API error responses.
5. Edge case: when the API is behind a proxy/load balancer, the source IP is resolved from the appropriate forwarded header (e.g. `X-Forwarded-For`) rather than the immediate TCP peer.
6. Edge case: counters are bounded in memory/storage so a flood of unique IPs cannot cause unbounded growth (eviction or TTL-based cleanup).

## Notes / Context

- Touches `services/auth-api/handlers.go` and `services/auth-api/routes.go`; in-progress work on branch `jsmith/main` (commits: "wip: rate limiter middleware skeleton", "test: failing test for token issuance burst").
- Limit: **100 token issuances per minute per source IP**. Overage response: **HTTP 429** with **Retry-After** header.
- Implementation hint: a middleware on the token-issuance route is the natural fit, keeping handlers unchanged.
- Observability: emit a metric/log on 429 so abuse patterns are visible (exact metric name [needs more info]).

## Notes
Linked to the **Auth Hardening** initiative — abuse mitigation on the auth surface.

Story Points: M
Epic: WEBSVC-50
Assignee: [unassigned]
