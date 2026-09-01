---
name: docs-audit
description: Use when the user asks to "run a docs audit", "check docs freshness", "audit plugin docs", "find stale documentation", or wants to scan a Claude Code plugin marketplace repo for doc drift, coverage gaps, or consistency issues. It runs a ralph-loop convergence audit that auto-fixes human-facing supporting docs and flags issues in operational files (SKILL.md, agents, hooks, references), and opens a single GitHub issue summarizing findings.
---

# docs-audit

You are running the docs-audit skill. The result of this skill is exactly one GitHub issue, labeled per config, summarizing what is and isn't fresh in the consuming repo's documentation.

## Step 1 — Verify environment

Confirm the consuming repo is a Claude Code plugin marketplace by checking for `.claude-plugin/marketplace.json`:

```bash
if [[ ! -f .claude-plugin/marketplace.json ]]; then
  echo "ERROR: docs-audit only operates on plugin marketplace repos. No .claude-plugin/marketplace.json found."
  exit 1
fi
```

## Step 2 — Load config

Use the helper script — see `${CLAUDE_PLUGIN_ROOT}/references/helper-scripts.md` for the full contract:

```bash
DA="${CLAUDE_PLUGIN_ROOT}/scripts"
if [[ ! -f "$DA/load-config.sh" ]]; then
  echo "ERROR: CLAUDE_PLUGIN_ROOT does not resolve to the docs-audit plugin (\$DA=$DA)"
  exit 1
fi
CONFIG=$(bash "$DA/load-config.sh")
LOOP_MODE=$(echo "$CONFIG" | jq -r .loop_mode)
MAX_ITER=$(echo "$CONFIG" | jq -r .max_iterations)
```

If `load-config.sh` exits non-zero, surface the error and stop.

## Step 3 — Ensure .gitignore entries

Add `.docs-audit/` and `.docs-audit.local.json` to the consuming repo's root `.gitignore` if absent. Idempotent — only add lines that don't already match:

```bash
touch .gitignore
grep -qxF '.docs-audit/' .gitignore || echo '.docs-audit/' >> .gitignore
grep -qxF '.docs-audit.local.json' .gitignore || echo '.docs-audit.local.json' >> .gitignore
```

If either line was added, commit:

```bash
git add .gitignore
git diff --cached --quiet || git commit -m "chore: add docs-audit state to .gitignore"
```

## Step 4 — Detect loop mode

```bash
case "$LOOP_MODE" in
  ralph-loop)
    if [[ ! -d "$HOME/.claude/plugins/cache/claude-plugins-official/ralph-loop" ]]; then
      echo "ERROR: loop_mode is 'ralph-loop' but the ralph-loop plugin is not installed."
      exit 1
    fi
    EFFECTIVE_MODE="ralph-loop"
    ;;
  inline)
    EFFECTIVE_MODE="inline"
    ;;
  auto|*)
    if [[ -d "$HOME/.claude/plugins/cache/claude-plugins-official/ralph-loop" ]]; then
      EFFECTIVE_MODE="ralph-loop"
    else
      EFFECTIVE_MODE="inline"
    fi
    ;;
esac
```

## Step 5 — Dispatch

Build the audit prompt body. `audit-prompt.md` is a template: substitute the two
path placeholders with absolute paths here, once, before dispatch.

```bash
PROMPT=$(sed \
  -e "s|__DOCS_AUDIT_SCRIPTS__|${CLAUDE_PLUGIN_ROOT}/scripts|g" \
  -e "s|__DOCS_AUDIT_REFS__|${CLAUDE_PLUGIN_ROOT}/references|g" \
  "${CLAUDE_PLUGIN_ROOT}/references/audit-prompt.md")
```

This substitution is not cosmetic. Ralph-loop's Stop hook re-feeds the prompt body
on every subsequent iteration, outside this skill's context, where neither
`${CLAUDE_PLUGIN_ROOT}` nor a marketplace-relative path resolves. Only absolute paths
survive the hand-off.

Verify no placeholder survived before dispatching:

```bash
case "$PROMPT" in *__DOCS_AUDIT_*) echo "ERROR: placeholder substitution failed"; exit 1 ;; esac
```

If `EFFECTIVE_MODE == "ralph-loop"`, instruct the user (and yourself) to invoke the ralph-loop skill with the audit prompt as the body:

> Hand off to ralph-loop. Run:
>
> ```
> /ralph-loop "$PROMPT" --completion-promise "DOCS-AUDIT-COMPLETE" --max-iterations $MAX_ITER
> ```
>
> Note: ralph-loop also recognizes the `<promise>DOCS-AUDIT-TIMEOUT</promise>` form as completion.

If `EFFECTIVE_MODE == "inline"`, execute `$PROMPT` — the substituted body, not the template file — directly in the current session: follow its phases (0–4) iteratively, looping back to Phase 0 on `STATUS=CONTINUE` and breaking out on `DONE` or `TIMEOUT`. The completion-promise emission is omitted in inline mode (it is meaningful only to ralph-loop's Stop hook).

In either mode, the skill is finished when the GitHub issue has been created and the `.docs-audit/state/run-*/` directory has been cleaned up.
