#!/usr/bin/env bash
set -euo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ERRORS=0

# Validate JSON files
for json_file in \
  "$PLUGIN_ROOT/.claude-plugin/plugin.json" \
  "$PLUGIN_ROOT/deep.example.json"; do
  if python3 -m json.tool "$json_file" > /dev/null 2>&1; then
    echo "  OK  $json_file"
  else
    echo "FAIL  $json_file — invalid JSON"
    ERRORS=$((ERRORS + 1))
  fi
done

# Validate marketplace.json
MARKETPLACE="$(cd "$PLUGIN_ROOT/../.." && pwd)/.claude-plugin/marketplace.json"
if [[ -f "$MARKETPLACE" ]]; then
  if python3 -m json.tool "$MARKETPLACE" > /dev/null 2>&1; then
    echo "  OK  marketplace.json"
    # Verify deep plugin is registered
    if python3 -c "
import json, sys
d = json.load(open('$MARKETPLACE'))
names = [p['name'] for p in d['plugins']]
if 'deep' not in names:
    print('FAIL: deep not registered in marketplace.json')
    sys.exit(1)
print('  OK  deep registered in marketplace.json')
"; then : ; else
      ERRORS=$((ERRORS + 1))
    fi
  else
    echo "FAIL  marketplace.json — invalid JSON"
    ERRORS=$((ERRORS + 1))
  fi
fi

# Validate SKILL.md frontmatter
for skill_dir in "$PLUGIN_ROOT/skills"/*/; do
  skill_file="$skill_dir/SKILL.md"
  skill_name=$(basename "$skill_dir")
  if [[ ! -f "$skill_file" ]]; then
    echo "FAIL  $skill_name — missing SKILL.md"
    ERRORS=$((ERRORS + 1))
    continue
  fi
  result=$(python3 -c "
import sys
content = open('$skill_file').read()
if not content.startswith('---'):
    print('missing frontmatter')
    sys.exit(1)
try:
    fm_end = content.index('---', 3)
except ValueError:
    print('unclosed frontmatter')
    sys.exit(1)
fm = content[3:fm_end]
for field in ['name:', 'description:', 'version:']:
    if field not in fm:
        print(f'missing {field}')
        sys.exit(1)
print('ok')
" 2>&1)
  if [[ "$result" == "ok" ]]; then
    echo "  OK  $skill_name/SKILL.md"
  else
    echo "FAIL  $skill_name/SKILL.md — $result"
    ERRORS=$((ERRORS + 1))
  fi
done

# Verify all 7 skills exist
EXPECTED_SKILLS=(deep-research deep-persona deep-blueprint deep-checklist deep-profession deep-generate deep-workflow)
for skill in "${EXPECTED_SKILLS[@]}"; do
  if [[ ! -f "$PLUGIN_ROOT/skills/$skill/SKILL.md" ]]; then
    echo "FAIL  skills/$skill/SKILL.md — file missing"
    ERRORS=$((ERRORS + 1))
  fi
done

# Verify all reference files exist
EXPECTED_REFS=(profession-profile-schema.md research-report-schema.md output-formats.md helper-scripts.md)
for ref in "${EXPECTED_REFS[@]}"; do
  if [[ ! -f "$PLUGIN_ROOT/references/$ref" ]]; then
    echo "FAIL  references/$ref — file missing"
    ERRORS=$((ERRORS + 1))
  else
    echo "  OK  references/$ref"
  fi
done

# Verify the helper scripts exist and are executable
EXPECTED_SCRIPTS=(deep-config.sh deep-artifact.sh deep-workflow.sh)
for script in "${EXPECTED_SCRIPTS[@]}"; do
  if [[ ! -x "$PLUGIN_ROOT/scripts/$script" ]]; then
    echo "FAIL  scripts/$script — missing or not executable"
    ERRORS=$((ERRORS + 1))
  else
    echo "  OK  scripts/$script"
  fi
done

echo ""
if [[ $ERRORS -eq 0 ]]; then
  echo "All checks passed."
  exit 0
else
  echo "$ERRORS check(s) failed."
  exit 1
fi
