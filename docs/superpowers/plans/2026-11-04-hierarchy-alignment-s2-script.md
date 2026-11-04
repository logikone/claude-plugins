# Hierarchy Alignment, Stage 2: The Script — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the mechanical layer of hierarchy alignment: `jw-align.sh` with `check` and `merge`, its jq program, a `hierarchy` reader in `jw-config.sh`, and hermetic tests. The same Jira state always gives the same report.

**Architecture:** One jq program, `jw-align.jq`, with two modes, `check` and `merge`. Both modes share the definitions for the summary, the rank, and the warnings. A thin shell wrapper reads the config, parses flags, and maps program errors to exit codes. Both subcommands print with `jq -S -c`, so object key order never depends on how an object was built. The anchor property test says that merging two chunk reports gives the same bytes as checking the whole pile.

**Tech Stack:** Bash 3.2, jq with 1.6 built-ins only, shell tests that run under `/bin/bash`.

**Spec:** `docs/superpowers/specs/2026-11-03-hierarchy-alignment-design.md`. This plan implements its Stage 2. The spec sections "Mechanical layer", "Cards", "Hard signals", "Order", "Configuration", "Never-hide rules", and "Testing" bind. Stage 1 shipped the documents the script reads: `references/hierarchy.md` and the three container templates in `references/issue-templates.md`.

## Global Constraints

- jq 1.6 built-ins only. Never use `trim`, `ltrim`, `rtrim`, `abs`, `pick`, `toarray`, `add(f)`, or `have_literal_numbers`. Always write `else` in an `if`. Never use `strptime`, `mktime`, or `todate`, because they lean on the C library. Dates use integer arithmetic.
  - The development machine runs jq 1.8 and CI runs jq 1.7, so a default run catches no 1.7-only construct.
  - Task 1, Step 0 installs a real jq 1.6 outside the repository. `JQ16_DIR` names its directory.
  - Every step that runs a test file also runs it with `PATH="$JQ16_DIR:$PATH"` in front. A task passes only when both runs pass.
  - Each task's verify step still greps for the forbidden names, as a cheap extra guard.
- Bash 3.2 only. Never use `mapfile`, associative arrays, `${var,,}`, or `&>>`.
- Tests are hermetic and run under `/bin/bash`. Each test builds a throwaway root with `mktemp -d`, sets `CLAUDE_PROJECT_DIR`, and removes the root. No test reads the real config or the network.
- The code names exactly one level number: `EPIC_LEVEL`, set to 1. Jira fixes the Epic level. The program uses it for the last step of level resolution, for `meta.applies`, and for the container test. Everything else reads levels from the input.
- Prose follows Simplified Technical English. This covers script comments and `references/helper-scripts.md`.
- No organization names, internal links, or ticket keys in any file or commit message. Fixture keys use the prefix `PROJ`. A key from another project uses the prefix `OTHER`.
- Every task commit bumps `plugin.json` and the matching `marketplace.json` entry together. The repository rule requires a bump on every plugin change, and CI compares each push with the commit before it. Task 1 moves 0.16.1 to 0.17.0. Tasks 2 to 6 move to 0.17.1, 0.17.2, 0.17.3, 0.17.4, and 0.17.5.
- No git push. No Co-Authored-By footer in commit messages.
- Exit codes. 0: a report printed. 2: a usage error, bad input, an unreadable config, or reports that cannot merge. 3: a retryable failure. A retryable failure prints one JSON object on stdout, `{"error": <name>, ...}`, and one line on stderr.

## Pinned decisions

The spec leaves these to the builder. Every task implements them as written here.

- **Files.** `scripts/jw-align.sh` (mode 755), `scripts/jw-align.jq` (mode 644), `scripts/tests/align-lib.sh` (sourced by the tests, never run alone), `scripts/tests/jw-align-test.sh`, `scripts/tests/jw-align-merge-test.sh`, and `scripts/tests/jw-align-contract-test.sh`.
- **Command line.** `jw-align.sh check [--today YYYY-MM-DD] [FILE]` reads FILE, or stdin when FILE is absent or `-`. `jw-align.sh merge [--expect NAME=COUNT]... REPORT_FILE...` reads one or more `check` outputs. `NAME` is `total`, `no_parent`, or `priority:<name>`. `COUNT` is a non-negative integer.
- **Input to `check`.** One object with `issues`, `ancestors`, and `types`.
  - `issues` and `ancestors` each hold an array of issues, or an object with a `nodes` array, or a whole search response, `{"issues": {"nodes": [...]}}`.
  - `types` holds an array of `{name, hierarchyLevel}`, or the metadata response, `{"issueTypes": [...]}`.
  - An issue is `{key, fields}`. The fields are `summary`, `status`, `issuetype`, `priority`, `labels`, `parent`, `duedate`, `issuelinks`, and for an ancestor also `description` and `updated`.
  - A required key must be present. Its value may be `null`, or `[]` for `labels` and `issuelinks`. A missing key exits 2 and names the issue and the key. A dropped field would otherwise lose a verdict, a flag, or a hard signal in silence.
    - Pile issue: `status`, `issuetype`, `priority`, `labels`, `parent`, `duedate`, `issuelinks`.
    - Ancestor: `status`, `issuetype`, `priority`, `parent`, `duedate`, `description`, `updated`.
    - Nested parent: `issuetype`, `status`, `priority`.
    - Not required: `summary` and `assignee`, because they only display.
  - A status that is present but has an unknown category reads as null and counts as open. Only a missing `status` key fails.
  - A nested parent is `{key, fields: {issuetype, status, priority}}`, or the same three fields flat beside `key`.
  - A key must match `^[A-Za-z][A-Za-z0-9_]*-[0-9]+$`. The project is the text before the last hyphen.
  - A duplicate key inside `issues` exits 2.
- **Normalizers.** `level($key; $issuetype)` resolves a level in this order, and the first step that works wins:
  1. `hierarchyLevel`, read as a number or a numeric string.
  2. The level that `types` gives for the type name.
  3. `EPIC_LEVEL` for a type named Epic.

  When no step works, or `issuetype` is missing, the program fails with `jw-align: <key>: no hierarchy level for type "<name>"`, and the run exits 2. A dropped `hierarchyLevel` therefore never turns a container into a level-0 issue in silence.
  - `cat($status)` gives `new`, `indeterminate`, `done`, or null. It reads `statusCategory.key`, then maps `statusCategory.name` (To Do, In Progress, Done), then maps a status named Done.
  - `pname($priority)` reads a name from an object or a bare string.
  - A valid date matches `^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$`. An invalid `duedate` counts as no date.
- **Report.** An object with `meta`, `issues`, `cards`, `summary`, and `warnings`.
  - `meta`: `today`, `applies` (some type sits above `EPIC_LEVEL`), `anchor_type` (the configured name or null), `anchor_level`, and `hierarchy` (the resolved config block).
  - Each `issues[]` entry: `key`, `summary`, `issue_type`, `priority` (a name or null), `parent` (a key or null), `chain`, `chain_top_level`, `verdict`, `flags`, `hard_signals`, `sort_key`, `order`.
  - Each `chain[]` entry: `key`, `summary`, `type`, `level`, `status_category`, `priority`, and `external: true` when the entry comes from a nested parent object. The chain lists ancestors only, nearest first.
  - `chain_top_level` is the level of the last `chain` entry, and it is `null` when the chain is empty. The glossary says an issue with no parent has no chain top. The skill reads the issue's own level from the `types` it passed in.
  - Each `flags[]` entry: `{flag, keys}`, sorted by flag name. `keys` lists the ancestor keys the flag concerns. `chain_leaves_project` lists the external key. `skips_level` lists each parent that sits more than one level above its child. `fit_reviewed` lists the first parent.
  - `summary`: `count_in`, `verdicts` (all seven names, with zeros), and `flags` (all seven names, with the count of issues that carry each).
  - `warnings` holds strings. The only warning is "Most chains stop below the anchor level. Check `hierarchy.anchor_type`." It appears when more than half of the issues are `partial`.
  - A first-hop external parent raises `chain_leaves_project` too, and its verdict is `external`.
  - `issues[]` prints in natural key order in Task 2, and in `order` then natural key order from Task 4. Natural key order sorts by project prefix, then by the number.
- **Cards.** A card exists for each container in some issue's chain. A container is a chain entry from the project (not external) at `EPIC_LEVEL` or above. Only an `ancestors` entry carries a description, so each container must have one there.
  - A container found only in `issues` counts as missing. `check` exits 3 and lists its key in `missing_ancestors`, so a missing card never passes in silence.
  - A level-0 ancestor, such as a Story above a Sub-task, has no card and needs no `ancestors` entry. The chain may take it from `issues`.
- **Hard signals.** `hard_signals` is an array of strings in this order: `priority:<name>`, `type:<name>`, one date signal, then `blocks:<key>` for each blocked open issue, sorted by key. The two date signals exclude each other, and both are hard signals.
  - `overdue:<duedate>` when the valid `duedate` is before today.
  - `due_soon:<duedate>` when it is today, or later but on or before today plus `due_soon_days`.
  - Today is not overdue, as for `ancestor_overdue`.
  - A link counts when it meets three tests. It has an `outwardIssue`. The link type's `outward` phrase equals a `blocks_phrases` entry, ignoring case. The linked status category is not `done`.
- **`sort_key`.** Six components joined with the character U+0001. That character sorts below every printable character, so a shorter name sorts before a longer one that starts with it. The components are:
  1. `0` with a hard signal, else `1`.
  2. The verdict group: `aligned` 0, `anchor` 1, `partial` 2, `stale` 3, `external` 4, `intake` 5, `orphan` 6.
  3. The chain top priority token. A name in `priority_order` gives `1` plus its two-digit index. A name outside the list gives `2` plus the lowercase name, and no priority gives `2` alone. An empty chain gives `3`.
  4. The chain top status token: `0` for `indeterminate`, `1` for `new`, `2` for anything else, `3` when the chain is empty.
  5. The soonest valid `duedate` among the open, non-external containers in the chain, or `9999-12-31` when none.
  6. The issue's own priority token, built as in component 3 but never `3`.
  `order` is the 1-based dense rank of the `sort_key` among the issues in the report. Equal keys share a number.
- **Errors.** The program signals bad input with `error("jw-align: <message>")`. The shell prints `jw-align.sh: <message>` and exits 2. A missing parent prints `{"error": "missing_ancestors", "keys": [...]}` and exits 3. The keys are each parent that neither `ancestors` nor `issues` holds, and each container that only `issues` holds. They are unique and sorted.
- **`merge`.** It requires every report to carry the same `meta`, or it exits 2 and names the first differing field. It unions issues by key, ignoring `order` when it compares duplicates. It unions cards by key. A duplicate key whose entries differ exits 3 with `{"error": "conflicting_issues", "keys": [...]}`, and a differing card does the same with `"conflicting_cards"`. It recomputes `order`, `summary`, and `warnings` over the union. It then checks each `--expect` count and exits 3 with `{"error": "expect_mismatch", "mismatches": [{"name", "expected", "actual"}, ...]}` when any differs. `total` counts the union. `no_parent` counts issues whose `parent` is null. `priority:<name>` counts issues whose `priority` equals the name.
- **Config.** `jw-config.sh hierarchy` prints the resolved block. The shared file alone supplies it. A user value replaces a default key by key, and `required_sections` replaces per type name. A null value counts as unset. The defaults are in Task 1.

## Review Focus

Each line names an input the spec implies and no executable test pins. A reviewer checks it by reading, or by the one-off command named in the task.

- jq 1.6 compatibility. The jq 1.6 gate runs every test under a real 1.6, so most breakage shows there. A code path that no test reaches can still hide a 1.7 construct. The reviewer reads `jw-align.jq` for an `if` without `else`, a forbidden builtin, and any syntax newer than 1.6. Tasks 2 to 5 each run the grep.
- A template that an author leaves unfilled. Its bracketed placeholder text counts as section text, because the spec says any text counts. `references/helper-scripts.md` states this limit. Task 6.
- A description that shows a template inside a fenced code block. Label-like lines inside the fence still act as labels and boundaries. `references/helper-scripts.md` states this limit. Task 6.
- A pile of 300 issues with chains four hops deep. The run must stay interactive. A one-off timing run in Task 4.
- Non-ASCII text in summaries and descriptions. It must survive byte for byte. A one-off check in Task 3.
- Leaked organization wording, a ticket key outside `PROJ` and `OTHER`, or a hard-coded level number. A one-off grep in Tasks 2 and 6. It stays out of the repository, because a string grep makes a poor permanent test.

---

### Task 1: The `hierarchy` reader in `jw-config.sh`

**Files:**
- Modify: `plugins/jira-workflow/scripts/jw-config.sh`
- Modify: `plugins/jira-workflow/scripts/tests/jw-config-test.sh`
- Modify: `plugins/jira-workflow/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json` (0.16.1 to 0.17.0)

**Interfaces:**
- Produces: `bash jw-config.sh hierarchy` prints one compact JSON object. Task 2 passes it to the jq program. Its keys are:
  - `anchor_type`: a string or null.
  - `required_sections`: a map from type name to an array of section keys.
  - `hard_signals`: `priorities`, `types`, `due_soon_days`, and `blocks_phrases`.
  - `priority_order` and `intake_types`: arrays of strings.
- Produces: the plain `jw-config.sh` output carries `hierarchy` from the shared file only.
- Defaults: `anchor_type` null. `required_sections`: Strategic Initiative `[purpose, kpis, out_of_scope, decisions]`, Program `[purpose, kpis, in_scope, out_of_scope, decisions]`, Project `[purpose, in_scope, out_of_scope, ends_when]`, Epic `[purpose]`, and `"*"` `[purpose]`. `hard_signals`: priorities `["Highest","High"]`, types `["Incident"]`, `due_soon_days` 7, `blocks_phrases` `["blocks"]`. `priority_order` `["Highest","High","Medium","Low","Lowest"]`. `intake_types` `["Support","Incident"]`.

- [ ] **Step 0: Install jq 1.6 for the gate.** Run this once, and keep the binary outside the repository.
  - Make a new empty directory, `$CLAUDE_JOB_DIR/tmp/jq16`. Treat its contents as untrusted until the checksum matches.
  - Download `jq-osx-amd64` and the checksum list of release `jq-1.6` from `https://github.com/jqlang/jq/releases/download/jq-1.6/`.
  - Compare the SHA-256 of the binary with its line in the list. On a mismatch, or when the release lists no checksum, stop and ask the maintainer.
  - Save the binary as `jq` in that directory with mode 755, and set `JQ16_DIR` to the directory.
  - Run `PATH="$JQ16_DIR:$PATH" jq --version`. Expected: `jq-1.6`. Apple Silicon needs Rosetta for this binary.
  - When setup fails for a reason you cannot fix, ledger a ruling and fall back to the grep and the reviewer read. Say so in the final message.

- [ ] **Step 1: Write the failing tests** in `jw-config-test.sh`, after the existing cases. Add `run_cfg_err`, a variant of `run_cfg` that prints stderr and sets RC. Cases, each as `assert_eq` or a `jq -e` check:
  - `hierarchy with no config file prints the defaults`: the output equals the default object, compared with `jq -S`.
  - `a partial hard_signals block keeps the other defaults`: shared sets only `hard_signals.types` to `["Incident","Outage"]`. The output keeps `priorities`, `due_soon_days`, and `blocks_phrases` at their defaults.
  - `a listed required_sections type replaces its own default whole`: shared sets `Program` to `["purpose","kpis"]`. `Program` equals that array, `Epic` keeps `["purpose"]`, and `"*"` keeps `["purpose"]`.
  - `the star entry replaces the any-other-container rule`: shared sets `"*"` to `["purpose","ends_when"]`.
  - `an empty array stays empty`: shared sets `Epic` to `[]`. The output holds `"Epic": []`.
  - `a null value counts as unset`: shared sets `anchor_type` and `hard_signals.priorities` to null. The output holds the defaults.
  - `an unknown section key exits 2 and names it`: shared sets `Program` to `["purpose","scope"]`. RC is 2, and stderr names `hierarchy.required_sections.Program` and `scope`.
  - `a bad type exits 2 and names the key on stderr`, one case for each:
    - `hierarchy` as a string.
    - `anchor_type` as a number.
    - `required_sections` as an array.
    - A `required_sections` entry as a string.
    - `hard_signals.due_soon_days` as `"7"`, as `-1`, and as `1.5`.
    - `hard_signals.priorities` as a string.
    - `intake_types` as a string.
    - `priority_order` with a number inside.
  - `the local file cannot set hierarchy`: shared sets `anchor_type` to `Program`, and local sets it to `Epic`. The output holds `Program`. The plain `jw-config.sh` output holds the shared `hierarchy` too.
  - `an invalid local hierarchy block is ignored`: local sets `hierarchy` to a string. RC is 0.
  - `a local hierarchy key warns on stderr`: local sets `hierarchy` to `{"anchor_type": "Epic"}`. RC is 0, the output holds the shared values, and stderr is exactly `jw-config: .jira-workflow.local.json: hierarchy is ignored; set it in .jira-workflow.json`.
  - `no local hierarchy key gives empty stderr`.
  - `the plain read stays quiet`: `jw-config.sh` with no subcommand and a local `hierarchy` key prints nothing on stderr.
  - `a shared file that is not a JSON object still exits 2`: RC is 2.

- [ ] **Step 2: Run the tests and watch them fail.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-config-test.sh`
  Expected: FAIL lines for the new cases, and exit 1. The existing cases still pass.

- [ ] **Step 3: Implement in `jw-config.sh`.**
  - In `jw_merged_config`, merge the local file without its `hierarchy` key: `$s * ($l | del(.hierarchy))`.
  - Add the `hierarchy` subcommand. It reads the shared file with `_read_config_file "$_shared"`, validates `.hierarchy`, and deep-merges it over the defaults with jq `*`. A jq `*` replaces arrays and merges objects, so `required_sections` replaces per type name. Drop null values from the user block first.
  - Validation rules. Each failure prints `jw-config: <file>: hierarchy.<path> <problem>` and exits 2. `hierarchy` is an object. `anchor_type` is a string. `required_sections` is an object whose values are arrays that hold only the six section keys. The six keys are `purpose`, `kpis`, `in_scope`, `out_of_scope`, `decisions`, `ends_when`. `hard_signals` is an object. Its `priorities`, `types`, and `blocks_phrases` are arrays of strings. Its `due_soon_days` is a non-negative integer. `priority_order` and `intake_types` are arrays of strings.
  - When the local file has a `hierarchy` key, the `hierarchy` subcommand prints the one-line warning from the tests to stderr and still exits 0. Only that subcommand warns. The plain read never does, because many skills call it.
  - Do not reject unknown keys inside `hierarchy`, except inside a `required_sections` array.
  - Add the subcommand to the usage comment.

- [ ] **Step 4: Run the tests and watch them pass.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-config-test.sh && bash plugins/jira-workflow/scripts/tests/jw-dor-test.sh`
  Expected: every case PASS, both exit 0. The DoR test proves the merge change broke nothing.
  Then run both again with jq 1.6 in front: `PATH="$JQ16_DIR:$PATH" bash plugins/jira-workflow/scripts/tests/jw-config-test.sh && PATH="$JQ16_DIR:$PATH" bash plugins/jira-workflow/scripts/tests/jw-dor-test.sh`. Expected: the same result.

- [ ] **Step 5: Verify and commit.**
  - `grep -nE '\b(trim|ltrim|rtrim|abs|pick|toarray|have_literal_numbers)\b' plugins/jira-workflow/scripts/jw-config.sh`: no output.
  - Bump both version files to 0.17.0, then commit: `git add plugins/jira-workflow/scripts/jw-config.sh plugins/jira-workflow/scripts/tests/jw-config-test.sh plugins/jira-workflow/.claude-plugin/plugin.json .claude-plugin/marketplace.json`. Message: `feat(jira-workflow): read the hierarchy settings from the shared file only (0.17.0)`.

---

### Task 2: `jw-align.sh check` — input, chains, and verdicts

**Files:**
- Create: `plugins/jira-workflow/scripts/jw-align.sh`, `plugins/jira-workflow/scripts/jw-align.jq`
- Create: `plugins/jira-workflow/scripts/tests/align-lib.sh`, `plugins/jira-workflow/scripts/tests/jw-align-test.sh`
- Modify: both version files (0.17.1)

**Interfaces:**
- Consumes: `bash jw-config.sh hierarchy` from Task 1. A non-zero exit passes through.
- Produces: the `check` report from "Pinned decisions", with these fields filled in: `meta`, `issues[]` without `sort_key` and `order`, `summary`, and `warnings`. `cards` is `{}`. `hard_signals` is `[]`. The flags `ancestor_card_incomplete`, `ancestor_has_out_of_scope_text`, and `ancestor_overdue` never fire yet. Tasks 3 and 4 fill the rest.
- Produces: `align-lib.sh`, which every align test sources:
  - `types_json` prints the standard types array. Its entries are Strategic Initiative 4, Program 3, Project 2, Epic 1, Story 0, Bug 0, Task 0, Support 0, Incident 0, Sub-task -1.
  - `issue KEY TYPE LEVEL CAT PARENT [FIELDS_JSON]` prints one issue. CAT is `new`, `indeterminate`, or `done`. PARENT is a key or the word `null`. A key becomes a nested parent holding only `key`. `FIELDS_JSON` merges into `fields`.
  - `pile ISSUES_JSON ANCESTORS_JSON [TYPES_JSON]` prints the input object. The types default to `types_json`.
  - `run_align ARGS...` reads stdin, prints stdout, leaves stderr in `$ERR`, and returns the exit code.
  - `new_root` and `cfg <json>` follow `jw-dor-test.sh`.

- [ ] **Step 1: Write the failing tests** in `jw-align-test.sh`. Source `align-lib.sh`. Use the `assert_eq` and `assert_jq` harness of `jw-dor-test.sh`. Pass `--today 2026-11-04` in every case unless the case says otherwise. Groups and cases:
  - **Input and exits.**
    - `an empty pile gives count_in 0`: RC 0, `issues` is `[]`, `warnings` is `[]`.
    - RC 2 for each of: input that is not JSON, a missing `issues`, a missing `types`, an empty `types`, an unknown flag, `--today 2026-13-40`, an unreadable FILE, a key `123`, a key `proj-1x`, and a duplicate key in `issues`.
    - `a missing required key exits 2`: stderr names the issue key and the field. One case for each pile key (`status`, `issuetype`, `priority`, `labels`, `parent`, `duedate`, `issuelinks`), each ancestor key (`status`, `issuetype`, `priority`, `parent`, `duedate`, `description`, `updated`), and each nested parent key (`issuetype`, `status`, `priority`). Build the cases in a loop over those lists.
    - `null and empty values pass`: a null `priority`, `duedate`, `parent`, `description`, and `updated`, and an empty `labels` and `issuelinks`, give RC 0.
    - `a status with an unknown category passes`: the entry has a null `status_category` in `chain`, and counts as open.
    - `a missing summary and assignee pass`.
    - `FILE, "-", and stdin give identical bytes`.
    - `wrapped shapes match the plain arrays`: `issues` as `{"nodes": [...]}` and as `{"issues": {"nodes": [...]}}`, and `types` as `{"issueTypes": [...]}`, each give bytes identical to the plain form.
    - `a flat nested parent and a fields nested parent give the same external entry`.
    - `an invalid hierarchy config exits 2`.
  - **Levels and anchor.**
    - `level resolution`: read each level from `chain[].level`.
      - A `hierarchyLevel` that is present wins, and the string `"2"` gives 2. It wins when `types` disagrees.
      - A missing `hierarchyLevel` resolves through `types` by name.
      - A type named Epic that `types` does not list gives 1.
      - A nested external parent with no `hierarchyLevel` resolves through `types`, or exits 2.
    - `an unresolvable level exits 2`: an unknown type name, and a missing `issuetype`. Stderr names the key and, for the first, the type.
    - `the default anchor is the highest level in types`: `meta.anchor_level` equals the Strategic Initiative level.
    - `anchor_type Program sets the anchor`: `meta.anchor_level` equals the Program level and `meta.anchor_type` is `Program`.
    - `an anchor_type that names no type exits 2` and stderr holds the name.
    - `meta.applies` is true with a type above Epic, and false when the types stop at Epic.
    - `meta.today` echoes `--today`. Without the flag it matches `^[0-9]{4}-[0-9]{2}-[0-9]{2}$`.
  - **Chains and verdicts.** Config sets `anchor_type` to `Program` unless a case says otherwise.
    - `aligned`: Story under Epic under Project under Program. `verdict` is `aligned`. The chain keys run nearest first. `chain_top_level` is the Program level. Each chain entry carries `key`, `summary`, `type`, `level`, `status_category`, and `priority`.
    - `partial`: the same pile with no `anchor_type` gives `partial`.
    - `orphan`: a Story with a null parent gives `orphan`, an empty chain, and a null `chain_top_level`.
    - `intake`: a Support issue with no parent gives `intake`. An Incident under an Epic gives `intake`. A Bug with no parent gives `orphan`, and with config `intake_types` set to `["Bug"]` it gives `intake`.
    - `anchor`: a Program in the pile with no parent gives `anchor`. A Program under a Strategic Initiative gives `anchor`, and its chain is still listed. The first has a null `chain_top_level`, and the second has the Strategic Initiative level.
    - `precedence`: a Program-level Support issue gives `intake`, which beats `anchor`.
    - `external`: a Story whose parent is `OTHER-5` gives `external`. The chain holds one entry with `external: true`, whose type, level, status category, and priority come from the nested parent. The flags hold `chain_leaves_project` with keys `["OTHER-5"]`.
    - `a mid-chain leave`: Story under an Epic under `OTHER-7`, a Project. The verdict is not `external`. The chain has two entries and the last is external. The flag fires. `chain_top_level` is the Project level. With anchor Project the verdict is `aligned`, and with anchor Program it is `partial`.
    - `an external Done ancestor makes the issue stale`.
    - `stale`: a Done Epic above an In Progress Story gives `stale`, and `stale` beats `partial`. A Done Story under a Done Epic is not `stale`.
    - `a level-0 parent found only in issues resolves`: a Sub-task under a Story that only `issues` holds gives RC 0, and the chain holds that Story.
    - `a container found only in issues exits 3`: an Epic that only `issues` holds, above a Story, gives `.error` `missing_ancestors` and `.keys` with the Epic. The same Epic in `ancestors` gives RC 0.
    - `a missing parent exits 3`: stdout `.error` is `missing_ancestors`, `.keys` is sorted and unique across two issues that share a missing parent, stdout holds no `issues`, and stderr names the keys.
    - `an external parent needs no ancestors entry`: a Story under `OTHER-5` gives RC 0.
    - `a cycle exits 2`: Epic A under Epic B under Epic A, and an Epic that names itself. The run ends and stderr names the key.
    - `skips_level`: a Story directly under a Project fires it with keys of that Project. An adjacent chain does not.
    - `ancestor_not_started`: fires when an ancestor is `new` and the issue is `indeterminate`, with the ancestor keys. It does not fire when the issue is `new`. It fires for an external ancestor that is `new`.
    - `fit_reviewed`: fires with the first parent's key for the label `fit-ok-PROJ-12` under parent `PROJ-12`. It does not fire for `fit-ok-PROJ-13`, or with no label.
    - `a Sub-task under a Story`: the chain holds the Story at level 0 and no card exists. The Sub-task level is below 0.
  - **Summary and warnings.**
    - `summary lists every verdict and flag`: all seven verdict names and all seven flag names are present, with counts that match the entries. `count_in` equals the input count.
    - `the noise warning`: three `partial` issues of five give the exact warning text. Two of four give none. An empty pile gives none.
    - `issues print in natural key order`: PROJ-9 before PROJ-10.

- [ ] **Step 2: Run the tests and watch them fail.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-align-test.sh`
  Expected: FAIL on `an empty pile gives count_in 0`, because `jw-align.sh` does not exist. Exit 1.

- [ ] **Step 3: Implement the shell wrapper `jw-align.sh check`.** Follow `jw-dor.sh`: `set -euo pipefail`, `usage()`, a `cmd_check` that parses `--today`, FILE, and `-`. Validate `--today` against the date pattern. Default it with `date +%Y-%m-%d`. Read `bash "$CONFIG" hierarchy`, and pass a non-zero exit through. Run `jq -S -c --argjson cfg ... --arg today ... --arg mode check -f jw-align.jq`. Map a jq error with the prefix `jw-align: ` to exit 2 and a result whose `.error` is set to exit 3, as "Pinned decisions" says. Set mode 755.

- [ ] **Step 4: Implement `jw-align.jq` for mode `check`.** Define the normalizers and a `nodes` helper that accepts the three shapes. Index `ancestors` and `issues` by key with `INDEX`. For each pile issue, walk `fields.parent` with these rules:
  - Stop at a null parent.
  - Stop at a key from another project, and record the chain entry from the nested object.
  - Look up a same-project key in `ancestors`, then in `issues`.
  - Collect a key that neither holds. Also collect a key that only `issues` holds when its level is `EPIC_LEVEL` or above.
  - Fail on a revisited key.

  Then apply the verdict rules in the spec's order: `intake`, `anchor`, `orphan`, `external`, `stale`, `partial`, `aligned`. The anchor level comes from `cfg.anchor_type` through `types`, or the highest level. Compute the flags in this task and the summary and warnings. Leave `cards`, `hard_signals`, `sort_key`, and `order` for later tasks. The mode `merge` stays unimplemented.

- [ ] **Step 5: Run the tests and watch them pass.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-align-test.sh`
  Expected: every case PASS, exit 0.

- [ ] **Step 6: Verify and commit.**
  - `grep -nE '\b(trim|ltrim|rtrim|abs|pick|toarray|have_literal_numbers|strptime|mktime|todate)\b' plugins/jira-workflow/scripts/jw-align.jq plugins/jira-workflow/scripts/jw-align.sh`: no output.
  - `grep -rnE '\b[A-Z]{2,}-[0-9]+\b' plugins/jira-workflow/scripts/jw-align.sh plugins/jira-workflow/scripts/jw-align.jq plugins/jira-workflow/scripts/tests/align-lib.sh plugins/jira-workflow/scripts/tests/jw-align-test.sh | grep -vE 'PROJ-|OTHER-'`: no output.
  - Run the test file again with jq 1.6 in front, as the Global Constraints say. Expected: the same pass.
  - Bump to 0.17.1 and commit the five files and both version files: `feat(jira-workflow): add the alignment check for chains and verdicts (0.17.1)`.

---

### Task 3: Cards, sections, and the card flags

**Files:**
- Modify: `plugins/jira-workflow/scripts/jw-align.jq`
- Modify: `plugins/jira-workflow/scripts/tests/jw-align-test.sh`
- Create: `plugins/jira-workflow/scripts/tests/jw-align-contract-test.sh`
- Modify: both version files (0.17.2)

**Interfaces:**
- Consumes: the Task 2 report and `align-lib.sh`.
- Produces: `cards{}`. Task 6 documents it. Each card has these fields:
  - `type`, `level`, `status`, `status_category`, `priority`, `updated`, and `duedate`.
  - `sections`: a map from section key to verbatim text.
  - `missing`: the required keys with no text, in the canonical order `purpose`, `kpis`, `in_scope`, `out_of_scope`, `decisions`, `ends_when`.
- Produces: the flags `ancestor_card_incomplete`, `ancestor_has_out_of_scope_text`, and `ancestor_overdue`.
- Section rules. The label table is the one in `references/hierarchy.md`. A label owns its whole line, in a heading (`#` or `h2.`), in bold, or plain, with or without a trailing colon. The match ignores case. A section ends at the next markdown heading or the next alias line. An unknown heading ends the section and starts a dropped block. Two sections with one key join in document order with a newline. The text is verbatim, with leading and trailing blank lines removed. A section with no text is missing. The description may be a string, an ADF object, or null. Copy the `strip`, `unwrap`, and `adf_text` definitions from `jw-dor.jq`, and say so in a comment. Do not edit `jw-dor.jq`.
- Required sections come from `cfg.required_sections[<type name>]`, then `cfg.required_sections["*"]`.

- [ ] **Step 1: Write the failing tests** in `jw-align-test.sh`. Each case builds a Program, Epic, or Project ancestor with a `description`, runs `check`, and reads `cards`.
  - **Labels and boundaries.**
    - `every label form counts`: `## Purpose`, `### purpose`, `**Purpose**`, `**Purpose:**`, plain `Purpose`, plain `Purpose:`, and `h2. Purpose` each yield a `purpose` section with its text.
    - `a label with text on its own line does not count`: `Purpose: text` gives a missing `purpose`.
    - `a section ends at the next heading, and at the next alias line`.
    - `an unknown heading ends a section and drops its block`: `## Owner` followed by text adds nothing and the text does not join the section before it.
    - `section text is verbatim`: inner blank lines and list markers survive, and the outer blank lines go.
    - `two sections with one key join in document order`.
    - `the Epic template yields in_scope and out_of_scope`: `## Scope`, then `In scope:` and `Out of scope:` lines, each with a list line. The empty Scope adds nothing, and `missing` is `[]` for an Epic.
    - `an empty or whitespace-only section is missing`.
    - `a null description, a missing description, and an ADF description`: null and missing give every required section missing, and an ADF description gives the same sections as its markdown form.
  - **Required sections.**
    - One case per default row: Strategic Initiative, Program, Project, Epic, and a container of another type name at a level above Epic. A bare description with only a Purpose section gives the expected `missing` for each.
    - `config replaces one type whole`: `required_sections.Program` set to `["purpose"]` gives `missing` `[]` for a Program with only a Purpose. A Project keeps its default.
    - `the star entry covers an unlisted container`.
    - `an empty array requires nothing`.
    - `missing lists keys in the canonical order`, whatever the config order.
    - `a level-0 ancestor has no card and raises no card flag`.
    - `a card exists only for a container in a chain`: an unused entry in `ancestors` gets no card.
    - `a card carries its fields`: `type`, `level`, `status`, `status_category`, `priority`, `updated`, `duedate`.
  - **Flags.**
    - `ancestor_card_incomplete` fires with the keys of ancestors whose `missing` is not empty, and not otherwise.
    - `ancestor_has_out_of_scope_text` fires only when the out-of-scope section holds text.
    - `ancestor_overdue` fires for an open container with a past `duedate`. It does not fire for a Done container, for a container due today, for an invalid date, or for an external ancestor.
    - `silence never changes a verdict`: remove every out-of-scope section from every ancestor, and every verdict stays as it was.
  - **Contract test** `jw-align-contract-test.sh`. It ties the shipped documents to the program, through behavior:
    - `every alias in hierarchy.md maps to its key`: read the alias table rows from `references/hierarchy.md` with `awk`. For each alias, build a description `## <alias>` plus one line of text, run `check`, and assert the row's key holds that text.
    - `each shipped container template fills its own required sections`: extract the fenced block under "Strategic Initiative Format", "Program Format", "Project Format", and "Epic Format" from `references/issue-templates.md`. Use each as the description of a container of that type. The card's `missing` is `[]`.

- [ ] **Step 2: Run the tests and watch them fail.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-align-test.sh; bash plugins/jira-workflow/scripts/tests/jw-align-contract-test.sh`
  Expected: FAIL on the card cases, with `cards` empty. Exit 1 from both.

- [ ] **Step 3: Implement in `jw-align.jq`.** Add the section extractor as a function of the description and the config, the card builder, and the three flags. Build `cards` from the containers in the chains. Keep the Task 2 behavior unchanged.

- [ ] **Step 4: Run the tests and watch them pass.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-align-test.sh && bash plugins/jira-workflow/scripts/tests/jw-align-contract-test.sh`
  Expected: every case PASS, exit 0.

- [ ] **Step 5: Verify and commit.**
  - The forbidden-name grep from Task 2 on `jw-align.jq`: no output.
  - One-off non-ASCII check: run `check` on a pile whose ancestor description holds `Purpose` followed by `café — 日本語`. The card text must equal that string byte for byte.
  - Run both test files again with jq 1.6 in front. Expected: the same pass.
  - Bump to 0.17.2 and commit with the test files and both version files: `feat(jira-workflow): extract ancestor cards and raise the card flags (0.17.2)`.

---

### Task 4: Hard signals and order

**Files:**
- Modify: `plugins/jira-workflow/scripts/jw-align.jq`
- Modify: `plugins/jira-workflow/scripts/tests/jw-align-test.sh`
- Modify: both version files (0.17.3)

**Interfaces:**
- Consumes: the Task 3 report.
- Produces: `hard_signals`, `sort_key`, and `order` on every issue, and the print order `order` then natural key. The `sort_key` layout is in "Pinned decisions". Task 5 recomputes `order` from `sort_key`, so the jq definitions for the rank and print order must work on a list of issue entries. Name them `rank_issues` and `natural_key`.

- [ ] **Step 1: Write the failing tests** in `jw-align-test.sh`.
  - **Hard signals.**
    - `a priority in the list is a signal`: `priority:High` appears. Medium gives none.
    - `a type in the list is a signal`: an Incident gives `type:Incident`. Config `hard_signals.types` set to `[]` removes it.
    - `due soon`: with today `2026-11-04` and the default 7 days, a due date of 2026-11-04 and one of 2026-11-11 give `due_soon:<date>`, and 2026-11-12 gives none. With `due_soon_days` 0, today gives `due_soon:2026-11-04` and tomorrow gives none.
    - `overdue`: a due date of 2026-11-03 gives `overdue:2026-11-03` and no `due_soon:`. A date of 2024-03-01 gives `overdue:2024-03-01`. Both are hard signals, so the issue sorts before one without a signal.
    - `date arithmetic crosses boundaries`: today 2024-02-22 with 2024-02-29 gives `due_soon:`, and 2024-03-01 gives none (a leap year). Today 2025-12-28 with 2026-01-04 gives `due_soon:`, and 2026-01-05 gives none. Today 2024-03-01 with 2024-02-29 gives `overdue:`.
    - `an invalid due date gives no signal`.
    - `blocks`: an outward link with type phrase `blocks` to an open issue gives `blocks:PROJ-90`. A Done target gives none. A phrase `Blocks` matches. An inward link gives none. Config `blocks_phrases` set to `["gates"]` matches `gates` and not `blocks`.
    - `signals list in the pinned order`.
  - **Order.** Build piles with a flat priority unless the case says otherwise.
    - `a hard-signal issue sorts before every issue without one`, including an orphan with a signal against an aligned issue without one. Compare `order`.
    - `group order`: seven issues, one per verdict, get `order` 1 to 7 in the sequence aligned, anchor, partial, stale, external, intake, orphan.
    - `the chain top priority orders within a group`: a chain topped by High sorts before one topped by Low.
    - `a priority outside priority_order sorts after the listed ones, by name`: `Zeta` after `Alpha`, and both after `Lowest`. A missing priority sorts before a named unlisted one.
    - `Foo sorts before Foobar`, so the separator works.
    - `config priority_order changes the rank`.
    - `an in-progress chain top sorts before a to-do one`.
    - `date key`: the earlier open container date sorts first. A dated chain sorts before an undated one in the same group. A Done container's date is ignored. An external ancestor adds no date.
    - `an issue with no ancestor sorts after one with an ancestor in its group`.
    - `the own priority breaks the last tie`.
    - `equal keys share one order, and orders are dense`: orders form 1 to k with no gap.
    - `the key is not in the sort_key`: two issues with the same data and different keys share `sort_key` and `order`. PROJ-9 prints before PROJ-10.
    - `order does not depend on input order`: reverse the `issues` array and the output bytes stay identical.
    - `the same input twice gives identical bytes`.
  - **Never hide.**
    - `every input key appears exactly once` in the output, for a pile of mixed verdicts.
    - `a hard-signal issue never sorts below an issue without one`: check across a pile of 12 mixed issues.
    - `removing every out-of-scope section never lowers an order`: compare `sort_key` before and after.

- [ ] **Step 2: Run the tests and watch them fail.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-align-test.sh`
  Expected: FAIL on the new cases, with `hard_signals` empty and no `order`. Exit 1.

- [ ] **Step 3: Implement in `jw-align.jq`.** Add these definitions: a days-from-civil integer function for dates, the hard-signal builder, the token builders, `sort_key`, `rank_issues`, and `natural_key`. `rank_issues` ranks densely over `sort_key`, then sorts by `order` and `natural_key`. Use the `$today` argument only for due-soon and overdue.

- [ ] **Step 4: Run the tests and watch them pass.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-align-test.sh`
  Expected: every case PASS, exit 0.

- [ ] **Step 5: Verify and commit.**
  - The forbidden-name grep from Task 2 on `jw-align.jq`: no output.
  - One-off timing run. Generate a pile of 300 Stories with a script in the job temp directory. Spread them over 20 Epics, 5 Projects, 2 Programs, and 1 Strategic Initiative. Run `check` on it. Expected: under 5 seconds, and exit 0.
  - Run the test file again with jq 1.6 in front. Expected: the same pass. Time the 300-issue run under jq 1.6 too.
  - Bump to 0.17.3 and commit: `feat(jira-workflow): add hard signals and a deterministic order to the alignment check (0.17.3)`.

---

### Task 5: `jw-align.sh merge`

**Files:**
- Modify: `plugins/jira-workflow/scripts/jw-align.sh`, `plugins/jira-workflow/scripts/jw-align.jq`
- Create: `plugins/jira-workflow/scripts/tests/jw-align-merge-test.sh`
- Modify: `plugins/jira-workflow/scripts/tests/align-lib.sh` (add `split_pile`)
- Modify: both version files (0.17.4)

**Interfaces:**
- Consumes: `rank_issues`, the summary and warning definitions, and the report shape from Tasks 2 to 4.
- Produces: `jw-align.sh merge`. Its output has the same shape as a `check` report. Task 6 documents the contract.

- [ ] **Step 1: Write the failing tests** in `jw-align-merge-test.sh`. Source `align-lib.sh`. Build a pile of 9 mixed issues, with all ancestors. Add `split_pile PILE_JSON N` to `align-lib.sh`. It prints N chunk inputs that share `ancestors` and `types`, and deals the issues round-robin.
  - **Equivalence.**
    - `merging one report returns that report`: the bytes match.
    - `two chunks merge to the whole`: `merge(check(A), check(B))` is byte-identical to `check(A ∪ B)`. Repeat with three chunks.
    - `chunk order does not matter`.
    - `an issue in two chunks counts once`: the union has the issue once, and `count_in` counts it once.
  - **Recompute.**
    - `warnings come from the union`: one chunk that holds only `partial` issues carries the warning. The union stays at or under half, so the merged report has no warning.
    - `summary is recomputed`: `count_in` equals the union.
  - **Failures.**
    - `reports with different meta exit 2`: run one chunk with `--today 2026-11-04` and another with `--today 2026-11-05`. Stderr names `today`.
    - `a duplicate key with different data exits 3` with `error` `conflicting_issues` and the key. A change to `order` alone does not count.
    - `a card that differs exits 3` with `conflicting_cards`.
    - `--expect` mismatch exits 3 with `expect_mismatch`. Cover `total`, `no_parent`, and `priority:High`. Two wrong counts list both, sorted by name. All counts right exits 0.
    - `a priority name with a space works`: `--expect "priority:Very High=1"`.
    - RC 2 for each of: `--expect total`, `--expect total=x`, `--expect foo=1`, `--expect priority:=1`, a repeated name, no report files, an unreadable file, and a file that is not a report.

- [ ] **Step 2: Run the tests and watch them fail.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-align-merge-test.sh`
  Expected: FAIL on every case, because `merge` is not implemented. Exit 1.

- [ ] **Step 3: Implement `merge`.** In the shell, parse `--expect` into a JSON object with a pattern check and a duplicate check. Run `jq -S -c -s` over the report files with `--arg mode merge`. In the jq program, work in this order:
  1. Check the reports and their `meta`.
  2. Union the issues and cards, and report conflicts.
  3. Call `rank_issues`, and recompute the summary and the warnings.
  4. Check the expect counts.

  Reuse the Task 2 and Task 4 definitions without copying them.

- [ ] **Step 4: Run the tests and watch them pass.**
  Run: `bash plugins/jira-workflow/scripts/tests/jw-align-merge-test.sh && bash plugins/jira-workflow/scripts/tests/jw-align-test.sh`
  Expected: every case PASS, exit 0.

- [ ] **Step 5: Verify and commit.**
  - The forbidden-name grep from Task 2 on `jw-align.jq` and `jw-align.sh`: no output.
  - Run both test files again with jq 1.6 in front. Expected: the same pass.
  - Bump to 0.17.4 and commit: `feat(jira-workflow): merge chunk reports and check them against server counts (0.17.4)`.

---

### Task 6: Contract documentation and the stage gate

**Files:**
- Modify: `plugins/jira-workflow/references/helper-scripts.md`
- Modify: both version files (0.17.5)

**Interfaces:**
- Consumes: the finished script and report.
- Produces: the documented contract that Stage 3's skill reads. The skill calls the script as this document describes.

- [ ] **Step 1: Add a `jw-config.sh hierarchy` paragraph** to the `jw-config.sh` section of `references/helper-scripts.md`. State that it prints the resolved block, that the shared file alone supplies it, and that an invalid value exits 2. State that a `hierarchy` key in the local file draws one stderr warning and has no other effect.

- [ ] **Step 2: Add a section "`jw-align.sh` — the hierarchy alignment check"** after the `jw-dor.sh` section. Use the style of the `jw-dor.sh` section. Cover:
  - The two call forms, with a short example of each.
  - The input: the three keys and the accepted shapes.
  - The required keys for a pile issue, an ancestor, and a nested parent. A null value passes, and a missing key exits 2.
  - Every container parent needs an `ancestors` entry, even when `issues` holds it too.
  - The report: the fields, the flag list with its `keys`, the card shape, and a table of verdicts.
  - The exit codes, with the four exit-3 errors: `missing_ancestors`, `conflicting_issues`, `conflicting_cards`, and `expect_mismatch`.
  - What the skill does after an exit 3, and one rule for the clock:
    - After `missing_ancestors`, fetch the named keys into `ancestors`, and run again once.
    - After any other exit 3, fetch the whole pile again, rerun `check` on every chunk, and run `merge` once more.
    - The skill passes one `--today` value to every chunk run, so a run that crosses midnight cannot split the reports.
  - The `--expect` counts and how the skill gets them from count queries.
  - The known limits: placeholder text counts as section text, and label-like lines inside a fenced code block still count.
  - Never state a numeric level. Write "above the Epic level".
  - Change the sentence that says all six scripts need `Bash` to say seven, and name `jw-align.sh` in the list at the top of the file.

- [ ] **Step 3: Verify the document.**
  - `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory plugins/jira-workflow/references/helper-scripts.md`: exit 0.
  - `python3 ~/.claude/skills/lib/format-md-tables.py plugins/jira-workflow/references/helper-scripts.md`, then confirm the diff holds only whitespace changes in tables.
  - `grep -nE 'level [0-9]' plugins/jira-workflow/references/helper-scripts.md`: no output.
  - `git diff -U0 -- plugins/jira-workflow/references/helper-scripts.md | grep '^+' | grep -E '\b[A-Z]{2,}-[0-9]+\b' | grep -vE 'PROJ-|OTHER-'`: no output.
  - `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory plugins/jira-workflow/scripts/jw-align.sh plugins/jira-workflow/scripts/jw-align.jq`: exit 0. Reword any comment it flags.

- [ ] **Step 4: Run the stage gate.**
  - `bash ci/validate-plugins.sh` passes. It takes more than two minutes, so run it in the background and read its output file.
  - `PATH="$JQ16_DIR:$PATH" bash ci/validate-plugins.sh` passes too. Run it in the background as well.
  - A failure in a script this plan did not change is a finding for the maintainer. Report it in the final message, and do not fix it in this plan.
  - `bash ci/check-version-bumps.sh` passes.
  - `jq -r .version plugins/jira-workflow/.claude-plugin/plugin.json` and the marketplace entry both print 0.17.5.

- [ ] **Step 5: Bump and commit.** Move both version files to 0.17.5. Commit `references/helper-scripts.md` and both version files: `docs(jira-workflow): document the alignment check contract (0.17.5)`.
