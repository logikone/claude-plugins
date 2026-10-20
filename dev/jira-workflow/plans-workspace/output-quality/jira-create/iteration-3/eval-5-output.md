Type: Story
Project: WEBSVC
Summary: Implement OAuth provider for external service SSO authentication

Description:
As an external service integrator,
I want to authenticate users against our SSO via an OAuth provider,
so that external services can rely on our identity platform without managing their own credentials.

## Acceptance Criteria

1. Given a registered external client, when it initiates an OAuth 2.0 authorization code flow against `services/auth-api/oauth.go`, then the user is redirected through SSO and an authorization code is returned to the client's registered redirect URI.
2. Given a valid authorization code, when the client exchanges it at the token endpoint with valid client credentials, then a signed access token and refresh token are issued with the configured scopes.
3. Given an expired or revoked token, when a downstream service validates it, then the request is rejected with a `401` and an audit log entry is emitted.
4. Given an unregistered client_id or mismatched redirect_uri, when an authorization request is received, then the request is rejected before user interaction.

## Notes / Context

- New module: `services/auth-api/oauth.go` (currently empty on branch `jsmith/main`).
- Part of the SSO / OAuth Initiative — see [WEBSVC-100](https://your-domain.atlassian.net/browse/WEBSVC-100).
- Token signing keys, client registration storage, and rate limiting are out of scope for this story; track as follow-ups.
- Threat model review and security sign-off required before rollout (textbook DoR).

Story Points: L
Epic: WEBSVC-100
Assignee: [unassigned]
