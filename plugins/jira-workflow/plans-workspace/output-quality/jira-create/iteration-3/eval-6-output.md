Type: Story
Project: WEBSVC
Summary: Add SSO landing page for OAuth flow

Description:
As a user signing in via SSO,
I want a dedicated landing page for the OAuth flow,
so that I have a clear entry point and consistent experience when authenticating through our identity provider.

## Acceptance Criteria

1. Given an unauthenticated user, when they navigate to the SSO landing page, then they see a branded page with a clear "Sign in with SSO" call to action that initiates the OAuth flow.
2. Given a user clicks the SSO call to action, when the OAuth handshake completes successfully, then they are redirected to the originally requested destination (or a sensible default).
3. Given the OAuth provider returns an error or the user cancels, when control returns to the landing page, then a human-readable error state is displayed with a retry option.
4. Given a user is already authenticated, when they hit the landing page, then they are redirected straight to the post-login destination without re-prompting.

## Notes / Context

- Part of the **SSO / OAuth Initiative** ([WEBSVC-100](https://example.atlassian.net/browse/WEBSVC-100)).
- Backend handler scaffolding is in progress on branch `jsmith/main` (`services/auth-api/oauth.go`); this story covers the user-facing landing page that fronts that flow.
- Coordinate redirect URI and client config with the OAuth provider work already in flight under the initiative.

Story Points: M
Epic: WEBSVC-100
Assignee: [unassigned]
