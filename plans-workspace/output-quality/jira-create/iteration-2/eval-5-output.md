Type: Story
Project: WEBSVC
Summary: Implement OAuth provider for external service SSO authentication

Description:
As an external service integrator,
I want to authenticate users against our SSO via an OAuth provider,
so that external services can rely on our identity platform instead of maintaining their own credentials.

## Acceptance Criteria

1. Given a registered OAuth client, when it initiates an authorization code flow against `services/auth-api/oauth.go`, then the provider issues a valid authorization code redirect to the registered callback.
2. Given a valid authorization code, when the client exchanges it at the token endpoint, then the provider returns a signed access token and refresh token tied to the authenticated SSO user.
3. Given an expired or revoked token, when a downstream service validates it, then the provider rejects the request with the correct OAuth error response.
4. Given an unregistered or misconfigured client, when it attempts any OAuth flow, then the provider denies the request and logs the rejection.

## Notes / Context

- New provider lives in `services/auth-api/oauth.go` (added on branch `jsmith/main`).
- Scope covers authorization code + refresh token grant types for external services; client registration UX and additional grant types are out of scope for this story.
- Follow existing SSO session conventions; coordinate token signing keys with the auth-api config.

Story Points: L
Epic: WEBSVC-100
Assignee: [unassigned]
