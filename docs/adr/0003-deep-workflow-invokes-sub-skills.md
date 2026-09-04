---
status: accepted
---

# deep-workflow invokes its sub-skills instead of inlining them

`deep-workflow` calls `deep-profession`, `deep-research`, and `deep-generate`
through the `Skill` tool. It is the first skill in `deep` to declare `Skill` in
`allowed-tools`, and it deliberately breaks the precedent set by
`deep-profession`, which inlines its own sub-skills by prose reference ("follow
the logic from `deep:persona` Step 3").

## Considered Options

- **Inline by reference, as `deep-profession` does.** Rejected: a research
  orchestrator would have to restate two multi-step skills, each with their own
  cache handling, depth resolution, and output schema. `deep-profession` gets
  away with it because persona, blueprint, and checklists are each one
  generation step against a schema it already owns. `deep-research` and
  `deep-generate` are not, and prose copies of them would drift from the skills
  they copy with nothing to detect it.
- **Extract the shared logic into scripts both callers use.** Rejected for the
  research skills: what would move is the generation prompt itself, not path or
  config logic, and a prompt in a shell script is worse documentation than a
  prompt in a SKILL.md. (Path and config logic already lives in
  `deep-config.sh` and `deep-artifact.sh`, which is why they exist.)
- **Invoke through the `Skill` tool (chosen).** One definition of each research
  step, in the skill that owns it. Precedent exists in the repo:
  `jira-workflow`'s `jira-work` declares `Skill` and invokes
  `superpowers:test-driven-development` this way.

## Consequences

Invoking a skill is not calling a function, and two consequences shape the rest
of `deep-workflow`'s design:

- **The sub-skill's own prompts fire inside the run.** A cache prompt and a
  "want to scaffold a component?" offer belong to the standalone path, not to a
  workflow that already gated both. `--in-workflow` (and `--refresh`) exist on
  `deep-profession` and `deep-research` solely to suppress them. Reversing this
  ADR means deleting those flags.
- **`Skill` returns no value.** It loads the sub-skill's instructions into the
  running context; the workflow then follows them and resumes. So the artifact
  path travels through the conversation — which is why `--in-workflow` *prints*
  it, and why `deep-generate` reports what it wrote on a `COMPONENT:` line
  rather than the workflow inferring it — and the workflow's remaining stages can drift out of attention across a
  long sub-skill run. The run manifest is the answer to both: it is re-read from
  disk after every artifact rather than remembered.

A future reader should not "fix" the `Skill` dependency by inlining the research
skills back into the workflow. The flags and the re-anchor step are load-bearing
consequences of this decision, not incidental complexity.
