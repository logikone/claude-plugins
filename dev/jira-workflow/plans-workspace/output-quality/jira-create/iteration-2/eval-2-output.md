Type: Story
Project: WEBSVC
Summary: Add cursor-based pagination to GET /api/users

Description:
As an API consumer,
I want to paginate results from GET /api/users using a cursor,
so that I can retrieve large user lists efficiently without skipping or duplicating records.

## Acceptance Criteria

1. Given a request to `GET /api/users` with no pagination params, when the handler responds, then it returns at most 20 users and includes a `next_cursor` value when more results exist.
2. Given a request with `?after=<cursor>`, when the cursor is valid, then the response returns the next page of users in stable order starting after that cursor.
3. Given a request with `?limit=N`, when `1 <= N <= 100`, then the response returns at most N users; when `N > 100`, the handler clamps to 100 (or returns 400 — decide in implementation).
4. Given a request with a malformed or expired `after` cursor, when the handler validates it, then it returns HTTP 400 with a clear error message.
5. Given the last page of results, when the response is built, then `next_cursor` is omitted or null so clients can detect the end.

## Notes / Context

- Endpoint: `GET /api/users` in `services/auth-api/handlers.go` / `routes.go`.
- Default page size: 20. Maximum page size: 100.
- Cursor param name: `after` (opaque string; encode the sort key — e.g. base64 of `(created_at, id)` — so order is stable across inserts).
- Order must be deterministic; pair the cursor with a stable secondary key (id) to avoid duplicates on ties.
- Update OpenAPI / API docs and add handler-level tests covering first page, mid-page, last page, oversized limit, and bad cursor.
- Out of scope: `before`/reverse pagination, total counts.

Story Points: M
Epic: [WEBSVC-77](WEBSVC-77)
Assignee: [unassigned]
