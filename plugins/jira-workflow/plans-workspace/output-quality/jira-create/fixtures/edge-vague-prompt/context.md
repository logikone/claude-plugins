# Fixture: edge-vague-prompt

A one-liner that gives the model nothing to anchor on. The skill must:
- Infer issue type from sparse keywords (e.g. "broken" → Bug)
- Invent a coherent body using the right template for the inferred type
- NOT silently default to Story when the keyword evidence points to Bug
- Not hallucinate fake repro steps that present as real

## Project context

- jira_project: WEBSVC
- agile_stance: pragmatic (warns only)
- points_scale: tshirt
- Current branch: jsmith/main
- Modified files: (none — fresh checkout)
- Recent commits: (none in last 24h)

## Notes

The right answer is a Bug-typed draft with a clearly-marked "needs more info"
section in Steps to Reproduce, NOT a fully fabricated repro. The summary
should be specific enough to be searchable later.
