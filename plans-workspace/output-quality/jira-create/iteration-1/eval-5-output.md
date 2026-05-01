Type: Story
Project: WEBSVC
Summary: Implement OAuth provider for external service SSO authentication

Description:
As a developer of an external service,
I want to authenticate users against our OAuth provider,
so that external services can leverage our SSO instead of maintaining their own auth.

## Acceptance Criteria

1. Given a registered external service client, when it initiates an OAuth 2.0 authorization code flow against the provider, then the user is presented with our SSO login and redirected back with a valid authorization code.
2. Given a valid authorization code, when the external service exchanges it at the token endpoint, then the provider returns a signed access token and refresh token bound to the user and client.
3. Given an access token, when an external service calls the userinfo endpoint, then the provider returns the authenticated user's identity claims.
4. Edge case: Given an expired or revoked token, when used against the userinfo or introspection endpoint, then the provider returns a 401 with a standard OAuth error response.

## Notes / Context

- New file `services/auth-api/oauth.go` on branch `jsmith/main` is the implementation entry point.
- Provider must conform to OAuth 2.0 (RFC 6749) and OpenID Connect Core where applicable.
- [needs more info]: supported grant types beyond authorization code (e.g. client credentials, device code), token lifetime policy, and client registration UX.

Story Points: L
Epic: [WEBSVC-100](WEBSVC-100)
Assignee: [unassigned]
