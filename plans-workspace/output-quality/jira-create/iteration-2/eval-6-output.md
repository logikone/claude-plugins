Type: Story
Project: WEBSVC
Summary: Add SSO landing page for OAuth flow

Description:
As a user signing in via SSO,
I want a dedicated landing page during the OAuth flow,
so that I have a clear, branded entry point and consistent feedback while authentication completes.

## Acceptance Criteria

1. Given an unauthenticated user, when they initiate SSO sign-in, then they are routed to the new SSO landing page before being redirected to the OAuth provider.
2. Given a user returning from the OAuth provider, when the callback is processed, then the landing page shows progress state and transitions to the post-auth destination on success.
3. Given an OAuth error or denied consent, when the provider returns an error, then the landing page shows an actionable error state with a retry path.

## Notes / Context

- New handler scaffolded in `services/auth-api/oauth.go` on branch `jsmith/main`.
- Page must align with the SSO / OAuth Initiative scope; coordinate copy and branding with design.
- Telemetry: emit start, success, and failure events for the OAuth flow from this page.

Story Points: M
Epic: [WEBSVC-100](https://your-jira/browse/WEBSVC-100)
Assignee: [unassigned]
