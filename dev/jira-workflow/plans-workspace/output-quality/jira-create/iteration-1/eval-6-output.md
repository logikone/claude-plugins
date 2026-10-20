Type: Story
Project: WEBSVC
Summary: Add SSO landing page for OAuth flow

Description:
As a user signing in via SSO,
I want a dedicated landing page that initiates the OAuth flow,
so that I have a clear, branded entry point into authentication and a stable redirect target for the identity provider.

## Acceptance Criteria

1. Given an unauthenticated user navigates to the SSO landing page, when the page loads, then the OAuth authorization request is initiated against the configured identity provider.
2. Given the identity provider redirects back with a valid authorization code, when the landing page handles the callback, then the user is exchanged into an authenticated session and routed to their intended destination.
3. Given the identity provider returns an error or the user cancels, when the landing page receives the error response, then a human-readable error state is shown with a retry affordance and the failure is logged.
4. Edge case: Given a user arrives at the landing page already authenticated, when the page loads, then they are redirected straight to their destination without re-initiating OAuth.

## Notes / Context

- New handler lives in `services/auth-api/oauth.go` (modified on branch `jsmith/main`).
- Part of the SSO / OAuth Initiative — see epic link below.
- Provider configuration, allowed redirect URIs, and session-cookie settings: [needs more info].

## Notes

- Branch: `jsmith/main`
- Modified files: `services/auth-api/oauth.go` (new)
- Linked to the SSO / OAuth Initiative epic.

Story Points: M
Epic: WEBSVC-100
Assignee: [unassigned]
