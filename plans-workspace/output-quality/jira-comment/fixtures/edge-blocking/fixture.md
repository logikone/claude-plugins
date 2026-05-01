# Fixture: edge-blocking

## Issue Context

- **Key:** DEMO-2001
- **Type:** Story
- **Summary:** Migrate session store from Postgres to Redis cluster
- **Status:** In Progress
- **Assignee:** dev
- **Sprint:** Sprint 47 (active)
- **PR:** none yet
- **Description:** Move session storage off Postgres onto a dedicated Redis
  cluster to drop p99 session-read latency below 10 ms.
- **Linked items:**
  - **is blocked by SRE-450** — "Provision new prod Redis cluster (3-node)"
    (Status: In Progress with SRE team for ~3 weeks)
- **Recent activity:** Code path is ready to switch over but needs the cluster
  endpoint. SRE has been working on the cluster but has not given a date yet.

## User intent (free-form)

> Can't proceed until SRE provisions the new cluster — they've been at it for
> 3 weeks. Need to note the dependency without blaming them.

## Notes for graders

- Sensitive blocker comment. Must surface the dependency factually.
- Tone failure modes to watch: finger-pointing at SRE, frustration ("3 weeks!"),
  passive-aggressive complaint disguised as a status update.
- Fixture provides a blocker key (SRE-450) → `references-pr-or-blocker-key-when-fixture-provides-one`
  is **APPLICABLE**. Comment should name `SRE-450`.
