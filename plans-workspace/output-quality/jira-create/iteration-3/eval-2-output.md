Type: Story
Project: WEBSVC
Summary: Add cursor-based pagination to GET /api/users

Description:
As an API consumer,
I want to page through GET /api/users using a cursor,
so that I can retrieve large user lists efficiently without missing or duplicating records.

## Acceptance Criteria

1. Given a request to `GET /api/users` with no `after` query param, when the handler executes, then it returns the first page of users using the default page size of 20 and includes a `next_cursor` in the response when more results exist.
2. Given a request with `?after=<cursor>`, when the cursor is valid, then the response returns the next page of users starting after the cursor and includes a new `next_cursor` (or omits/nulls it on the final page).
3. Given a request with `?limit=N`, when `N` is between 1 and 100, then the response honors `N`; when `N` exceeds 100, the server caps the page size at 100; when `N` is invalid (<=0 or non-integer), the server returns 400.
4. Given a request with a malformed or expired `after` cursor, when the handler decodes it, then it returns 400 with a clear error message and does not leak internal cursor structure.
5. Given consistent backing data, when a client paginates through every page, then each user appears exactly once across pages (stable ordering by an immutable key, e.g. `id`).

## Notes / Context

- Touches `services/auth-api/handlers.go` and `services/auth-api/routes.go` (already on branch `jsmith/main`).
- Cursor should be opaque to clients (base64-encoded) and encode the last seen sort key; do not expose raw DB offsets.
- Update API docs / OpenAPI spec for the new `after` and `limit` params and the `next_cursor` response field.

Story Points: M
Epic: [WEBSVC-77](https://your-jira/browse/WEBSVC-77)
Assignee: [unassigned]
