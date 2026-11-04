#!/usr/bin/env bash
# Structure tests for references/issue-types/*.md, the per-type guides.
# A skill finds a guide by file name (the type name, lowercase, spaces turned
# into hyphens), and a repository's type_guide_dir replaces a guide by that same
# name. So the name rule and the nine-heading layout are contracts, not style.
# Headings inside fenced code blocks do not count: a guide may show a template.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GUIDES_DIR="$PLUGIN_ROOT/references/issue-types"
HEADINGS='Use when|Do not use when|Scale and duration|Owner|Required content|Parent and children|Ends when|Examples|Common mistakes'

PASS=0
FAIL=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

# The "## " headings of a guide, joined with "|", ignoring fenced code blocks.
headings_of() {
  awk '/^```/ { fence = !fence } !fence && /^## / { sub(/^## /, ""); print }' "$1" | paste -sd'|' -
}

# One "EMPTY:<heading>" line per "## " section that has no non-blank line.
empty_sections_of() {
  awk '
    /^```/ { fence = !fence }
    !fence && /^## / { if (h != "" && n == 0) print "EMPTY:" h; h = $0; n = 0; next }
    h != "" && NF { n++ }
    END { if (h != "" && n == 0) print "EMPTY:" h }
  ' "$1"
}

count=$(ls "$GUIDES_DIR"/*.md 2>/dev/null | wc -l | tr -d ' ')
have="no"
[[ "$count" != "0" ]] && have="yes"
assert_eq "yes" "$have" "guides directory holds at least one guide"

for f in "$GUIDES_DIR"/*.md; do
  [[ -f "$f" ]] || continue
  base=$(basename "$f" .md)

  # The first line must be "# <Name>". Anything else yields an empty slug.
  h1=$(head -1 "$f")
  slug=""
  if [[ "$h1" == "# "* ]]; then
    slug=$(printf '%s' "${h1#\# }" | tr '[:upper:]' '[:lower:]' | tr ' ' '-')
  fi
  assert_eq "$base" "$slug" "$base.md names its type in the H1"

  assert_eq "$HEADINGS" "$(headings_of "$f")" "$base.md carries the nine headings in order"

  assert_eq "" "$(empty_sections_of "$f")" "$base.md has text under every heading"
done

# hierarchy.md is the index. A guide it does not link is invisible to a reader,
# and a link to a guide that does not exist sends a reader nowhere.
HIERARCHY_DOC="$PLUGIN_ROOT/references/hierarchy.md"
have_doc="no"
[[ -f "$HIERARCHY_DOC" ]] && have_doc="yes"
assert_eq "yes" "$have_doc" "hierarchy.md exists"

if [[ -f "$HIERARCHY_DOC" ]]; then
  for f in "$GUIDES_DIR"/*.md; do
    [[ -f "$f" ]] || continue
    name=$(basename "$f")
    linked="no"
    grep -qF "issue-types/$name" "$HIERARCHY_DOC" && linked="yes"
    assert_eq "yes" "$linked" "hierarchy.md links $name"
  done

  broken=""
  for target in $(grep -oE 'issue-types/[A-Za-z0-9._-]+\.md' "$HIERARCHY_DOC" | sort -u); do
    [[ -f "$PLUGIN_ROOT/references/$target" ]] || broken="$broken $target"
  done
  assert_eq "" "$broken" "every guide link in hierarchy.md resolves"
fi

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
