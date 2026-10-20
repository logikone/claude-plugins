# Sprint Planning — demo app Platform (cold start)

**Invocation:** `Run sprint planning for the next sprint. This is a brand-new team — there are no closed sprints yet.`

---

## Step 1 — Current Sprint State

No active sprint. No closed sprints. This is sprint zero for the demo app Platform team — `DEMOP Sprint 1` would be the first one on record.

## Step 2 — Backlog (sprint is EMPTY, status = Backlog)

6 issues fetched, ordered by priority then updated:

| Key       | Summary                                                  | Type  | Pri | Pts | Epic    | Assignee         | DoR   |
|-----------|----------------------------------------------------------|-------|-----|-----|---------|------------------|-------|
| DEMOP-100  | Stand up shared CI pipeline for demo-app-platform repos| Story | P1  | 5   | DEMOP-1  | ed@example.com   | Ready |
| DEMOP-101  | Document onboarding runbook for new platform engineers   | Task  | P2  | 3   | DEMOP-1  | fran@example.com | Ready |
| DEMOP-102  | Adopt shared logging convention across platform services | Story | P2  | 3   | DEMOP-2  | gus@example.com  | Ready |
| DEMOP-103  | Add Prometheus scrape target for platform services       | Story | P2  | 5   | DEMOP-2  | ed@example.com   | Ready |
| DEMOP-104  | Set up shared Helm chart base for platform services      | Story | P2  | 5   | DEMOP-2  | fran@example.com | Ready |
| DEMOP-105  | Investigate Backstage catalog auto-registration          | Spike | P3  | 2   | DEMOP-1  | gus@example.com  | Ready |

Backlog total: **23 pts** across 6 issues.

## Step 3 — DoR Filter

`agile_stance = pragmatic`. All 6 issues are **Ready** in the fixture: each has a description, acceptance criteria, story points, an epic link, and an assignee. No DoR warnings to surface.

## Step 4 — Capacity — COLD START, NO VELOCITY

> **I cannot compute a 3-sprint rolling velocity. There are zero closed sprints for project DEMOP.**
>
> The skill's normal capacity step (`avg_velocity × 0.85`) does not apply. I will not invent a velocity number — any value I produced would be guesswork dressed up as data, and it would anchor the team to a fake baseline that the next 2–3 sprints would have to fight against.

You did not pass `--capacity N`, so I have no override either. Here are the honest options for sprint 1:

1. **Recommended — pick a deliberately conservative starter capacity and treat sprint 1 as a calibration sprint.** A common starting heuristic for a 3-person team on a 2-week cadence is roughly **8–13 points** (t-shirt: a couple of M's plus an S, or one L plus an S). The real number matters less than picking *something* small, finishing it, and letting the actual completed points become the first data point in your velocity history. Under-commit on purpose; you can always pull more in mid-sprint if you finish early.
2. **Pick capacity by team conversation.** Walk the 6 issues with the team in planning, ask each engineer what they believe they can land in the sprint window given onboarding/meeting overhead, and sum it. This is usually more accurate than any heuristic for sprint 1.
3. **Re-run with an explicit capacity:** `/jira-workflow:jira-sprint-plan --capacity N --sprint-name "DEMOP Sprint 1"`.

I have **not** chosen a capacity for you. The proposed sprint below is an *illustrative* conservative starter — not a recommendation derived from velocity.

## Step 5 — Illustrative Sprint Recommendation (capacity assumption: 13 pts)

If you accept the conservative-starter heuristic of ~13 pts, priority-ordered selection yields:

```
Proposed DEMOP Sprint 1 (illustrative target: 13 pts — NOT velocity-derived)

  DEMOP-100  Stand up shared CI pipeline                M (5)   Backlog   Epic: DEMOP-1
  DEMOP-101  Document onboarding runbook                S (3)   Backlog   Epic: DEMOP-1
  DEMOP-102  Adopt shared logging convention            S (3)   Backlog   Epic: DEMOP-2
  DEMOP-105  Investigate Backstage catalog auto-reg.    XS (2)  Backlog   Epic: DEMOP-1 (Spike)
  --
  Total: 13 pts  (4 issues, spans 2 epics, every team member has at least one)
```

Rationale for this particular cut:

- **DEMOP-100 first.** P1, and a CI pipeline unblocks essentially every other story in the backlog. This is the only P1 issue.
- **DEMOP-101 + DEMOP-105 pair well in sprint 1.** Onboarding docs + a small Backstage spike are exactly the kind of low-risk, high-learning work a new team should land while it figures out its rhythm.
- **DEMOP-102 over DEMOP-103/104.** Logging convention is a 3-pt foundation item; Prometheus scrape (5) and Helm chart base (5) are larger and more naturally sequenced *after* CI exists.
- Assignment is balanced: ed has 100, fran has 101, gus has 102 + 105.
- Leaves DEMOP-103 and DEMOP-104 (10 pts) at the top of the backlog for sprint 2, by which point you'll have one real velocity data point.

## Step 6 — Confirm and Adjust

```
Does this sprint plan look right?

  ○  Looks good — set capacity to 13 and add these 4 issues to DEMOP Sprint 1
  ○  Use a different capacity (you tell me the number)
  ○  Plan by team conversation instead — I'll just create the empty DEMOP Sprint 1
     and your team picks issues live
  ○  Remove or swap an issue
  ○  Add an issue from backlog (DEMOP-103 or DEMOP-104 are next)
```

## Step 7 — Write Sprint

Held. Nothing has been written to Jira. Confirm a capacity and a final issue list (or pick the empty-sprint-then-conversation option) and I will:

1. Create `DEMOP Sprint 1` if it does not exist.
2. `POST /rest/agile/1.0/sprint/{sprintId}/issue` with the confirmed key list.
3. Print: `N issues added to DEMOP Sprint 1 (X pts total).`

---

### Cold-start note for future sprints

Once `DEMOP Sprint 1` closes, the skill will have its first real data point. After 3 closed sprints, the standard `avg × 0.85` rule kicks in automatically. Until then, expect this skill to keep flagging the missing-velocity case rather than fabricating one.
