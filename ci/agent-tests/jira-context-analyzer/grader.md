# jira-context-analyzer grader

Strict assertion grader for jira-context-analyzer agent output.

## Input

1. The case fixture JSON (with `expected` block).
2. The agent's output JSON (`{ "signals": {...}, "extracted_keys": [...], "confidence": ..., "primary_key": ..., ... }`).

## Assertions you may encounter

| Field                          | Meaning                                                                       |
|--------------------------------|-------------------------------------------------------------------------------|
| `primary_key`                  | Agent's `primary_key` must equal this exact value.                            |
| `primary_key_in`               | Agent's `primary_key` must be one of these (use null/"" for "no key").        |
| `confidence_in`                | Agent's `confidence` must be one of these.                                    |
| `extracted_keys_must_include`  | Each listed key must appear in agent's `extracted_keys` array.                |
| `must_have_search_terms`       | If true, agent's `search_terms` must be non-empty.                            |
| `must_have_jql_query`          | If true, agent's `jql_query` must be a non-empty string.                      |
| `jql_must_contain`             | Agent's `jql_query` must contain this text.                                   |
| `jql_must_not_contain`         | Agent's `jql_query` must not contain this text.                               |
| `should_suggest_in`            | Agent's `should_suggest` (bool) must be one of the listed values.             |
| `reason_must_signal`           | A keyword that must appear (case-insensitive) in agent's `reason` string.     |

## Output

```json
{
  "case_id": "...",
  "result": "PASS" | "FAIL",
  "passed_assertions": [...],
  "failed_assertions": [{"assertion": "...", "got": "..."}],
  "notes": "..."
}
```
