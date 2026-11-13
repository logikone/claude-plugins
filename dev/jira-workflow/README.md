# jira-workflow development files

This directory holds the test plans and eval data for the jira-workflow plugin.
It sits outside `plugins/jira-workflow/` so that a plugin install does not
download it.

- `plans/` holds the layered testing plans.
- `plans-workspace/` holds the eval sets, the discipline scenarios, and the
  recorded runs.
- `eval/` holds the retrieval eval. It scores the ranking of `similar_issues`
  and `parent_candidates` against the local mirror.

`make trigger-eval` and `make discipline-test` read from here. See the
`Makefile` at the repository root.

## Retrieval eval

`make retrieval-eval` scores how well the mod ranks issues. It needs `bun` and a
mirror, which any ranking tool builds in a configured repo. It makes no Jira call.

The mirror is the answer key. Each case hides a fact that the mirror holds, and the
eval checks whether the ranking finds it again:

| Task | The query | The ranking must return |
| --- | --- | --- |
| `parent` | an issue | its current parent, among the open containers one level up |
| `sibling:summary` | the summary of an issue | another child of the same parent |
| `sibling:full` | the summary and description | another child of the same parent |
| `duplicate:summary`, `duplicate:full` | an issue marked as a duplicate | its original, or another duplicate of it |

`parent` is exact: each issue has one parent. `sibling` is a stand-in for "find the issue that
covers the same work", because children of one parent share a subject. It is a proxy. Read it as
a trend, not as the true rate of duplicate detection. The `duplicate` task is the real one. It
runs only when you pass `--pairs FILE`, a JSON array of `[duplicate, original]` keys. Keep that
file outside the repo, because it holds ticket keys from your own Jira.

The columns are `hit@k`, `MRR`, and `none`. `hit@k` is the share of cases with a relevant issue in
the top k. `MRR` is the mean reciprocal rank of the first relevant issue. `none` counts the cases
where no relevant issue came back at all. The eval skips and counts an issue with no answer to
find, such as one with a closed parent.

```bash
make retrieval-eval                                  # every case, about 5 minutes
make retrieval-eval ARGS="--sample 100"              # 100 cases per task, about 20 seconds
make retrieval-eval ARGS="--slices --misses 10"      # cut by level and description, and show misses
make retrieval-eval ARGS="--pairs ~/dup-pairs.json"  # add the duplicate task
make retrieval-eval ARGS="--json"                    # scores as JSON, to compare two runs
make retrieval-eval-test                             # unit tests of the eval itself
```

The baseline, `bm25`, calls `rankParents` and `rankSimilar` of the mod, so it measures the shipped
tools. To score another ranking, add a `Variant` to `eval/variants.ts`. Pass `--variant NAME` once
for each variant, or `--variant all`, and every variant scores the same cases. The `terms-N`
variants rank with a cap of N query terms. `terms-24` is the ranking that `parent_candidates`
had before 0.24.1, and `similar_issues` still has it. A `--sample` run is for fast iteration: its
numbers move a few points from the full run. `--task NAME` scores one task. Use it with `--pairs`,
because the duplicate task has few cases and runs in about a second.
