Type: Story
Project: WEBSVC
Summary: Add cursor-based pagination to GET /api/users

Description:
As a consumer of the users API,
I want to page through GET /api/users results using a cursor,
so that I can retrieve large user lists efficiently without skipping or duplicating records when the underlying data changes.

## Acceptance Criteria

1. Given a client calls `GET /api/users` with no pagination parameters, when the response is returned, then it includes the first 20 users and a `next_cursor` value (or `null` when no more results exist).
2. Given a client calls `GET /api/users?after=<cursor>`, when the cursor is valid, then the response returns the next page of up to 20 users starting after the cursor position.
3. Given a client calls `GET /api/users?limit=50&after=<cursor>`, when `limit` is between 1 and 100 inclusive, then the response honors the requested page size.
4. Given a client calls `GET /api/users?limit=200`, when `limit` exceeds the maximum, then the API returns `400 Bad Request` with an error message indicating the max page size is 100.
5. Given a client calls `GET /api/users?after=<malformed-or-expired-cursor>`, when the cursor cannot be decoded, then the API returns `400 Bad Request` with a clear error.
6. Edge case: when the result set is empty or the final page is reached, `next_cursor` is `null` and clients can stop paging.
7. Response shape is documented (OpenAPI / handler docs updated) and includes `data: [...]`, `next_cursor`, and `limit`.

## Notes / Context

- Endpoint: `GET /api/users` in `services/auth-api/handlers.go` / `routes.go`.
- Default page size: **20**. Maximum page size: **100**. Pagination style: **cursor-based** via the `after` query parameter.
- Cursor should be opaque to clients (e.g. base64-encoded), stable across requests, and tied to a deterministic sort order (e.g. `created_at, id`) so pages don't shift under concurrent writes.
- Out of scope: offset/page-number pagination, changes to other list endpoints.

## Notes
[needs more info] on whether existing clients depend on the current unpaginated response shape — confirm before changing the default behavior, or gate via a versioned response.

Story Points: M
Epic: [WEBSVC-77](https://your-domain.atlassian.net/browse/WEBSVC-77)
Assignee: [unassigned]
