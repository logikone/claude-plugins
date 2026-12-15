#!/usr/bin/env bash
# Self-test for ci/gate.sh: the one command to run before a commit or a push. The
# gate runs the validator, then runs it again under the oldest supported jq when a
# changed file could behave differently there, then checks the version bumps. The
# real stages take minutes, so each case points the gate at a fixture ci directory
# whose stage scripts only log what they saw.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CI_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
GATE="$CI_DIR/gate.sh"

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

assert_match() {
  local pattern="$1" text="$2" desc="$3"
  if printf '%s' "$text" | grep -Eq -- "$pattern"; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (pattern '$pattern' not in: $text)"; ((FAIL++)) || true
  fi
}

# --- needs_compat: which changed files call for the old-jq pass -----------------

# shellcheck source=../gate.sh
. "$GATE"

# The gate runs this file in its selftests stage, and a developer sets JQ_COMPAT_DIR
# for that run. Every case that needs the variable sets it for itself, so a value that
# leaks in from outside would only change the cases that expect it to be unset.
unset JQ_COMPAT_DIR

decide() { if printf '%s' "$1" | needs_compat; then echo yes; else echo no; fi; }

assert_eq "no" "$(decide $'README.md\nplugins/x/.claude-plugin/plugin.json\nplugins/x/skills/a/SKILL.md')" \
  "documents and manifests need no old-jq pass"
assert_eq "yes" "$(decide $'README.md\nplugins/x/scripts/jw-thing.sh')" "a shell script needs the pass"
assert_eq "yes" "$(decide $'plugins/x/scripts/thing.jq')" "a jq program needs the pass"
assert_eq "yes" "$(decide $'plugins/x/scripts/tests/thing-test.sh')" \
  "a test script needs the pass, because its jq filters run under the old jq too"
assert_eq "no" "$(decide '')" "no changed file needs no pass"
assert_eq "no" "$(decide $'notes.sh.md\ndir.sh/readme.md')" "only the end of the name counts"

# grep -q stops at the first match, and the writer then dies of SIGPIPE. Under
# pipefail that read as "no match" on a real repo, which lists many files. The
# match comes first here, and a long list follows it.
big_list() { echo "plugins/x/scripts/first.sh"; seq 1 200000 | sed 's|^|docs/page-|; s|$|.md|'; }
assert_eq "yes" "$(if big_list | needs_compat; then echo yes; else echo no; fi)" \
  "a match at the top of a long list still counts"

# --- The stages, against a fixture ci directory --------------------------------

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# make_fixture NAME: a git repo with a ci directory whose stages log to $T/NAME.log.
# The validate stage logs the jq version that it finds first on PATH.
make_fixture() {
  local root="$T/$1"
  mkdir -p "$root/ci"
  : > "$T/$1.log"
  cat > "$root/ci/validate-plugins.sh" <<STUB
#!/usr/bin/env bash
echo "validate saw \$(jq --version)" >> "$T/$1.log"
if [ -n "\${VALIDATE_ONLY_FILE:-}" ]; then echo "only: \$(tr '\\n' ' ' < "\$VALIDATE_ONLY_FILE")" >> "$T/$1.log"; fi
[ -z "\${STUB_VALIDATE_FAILS:-}" ]
STUB
  cat > "$root/ci/check-version-bumps.sh" <<STUB
#!/usr/bin/env bash
echo "versions ran" >> "$T/$1.log"
STUB
  echo "# fixture" > "$root/README.md"
  git -C "$root" init -q
  git -C "$root" add -A
  git -C "$root" -c user.name=t -c user.email=t@t commit -q -m init
}

# fake_jq DIR VERSION: a directory that holds a jq which prints VERSION.
fake_jq() {
  mkdir -p "$1"
  printf '#!/usr/bin/env bash\necho "%s"\n' "$2" > "$1/jq"
  chmod +x "$1/jq"
}

# run_gate NAME ARGS...: run the gate on the fixture. Sets OUT and RC.
run_gate() {
  local name="$1"; shift
  OUT=$(GATE_CI_DIR="$T/$name/ci" bash "$GATE" "$@" 2>&1)
  RC=$?
}

make_fixture never
run_gate never --compat=never
OUT_NEVER="$OUT"
assert_eq "0" "$RC" "--compat=never exits 0 when the stages pass"
assert_eq "validate saw $(jq --version)
versions ran" "$(cat "$T/never.log")" "--compat=never runs the validator once, then the version check"
assert_match 'validate +PASS +[0-9]+s' "$OUT" "the summary lists the validate stage with its seconds"
assert_match 'compat +skipped +\(--compat=never\)$' "$OUT" "the summary says that compat was skipped, and why, with no seconds"
assert_match 'versions +PASS' "$OUT" "the summary lists the version stage"

make_fixture always
run_gate always --compat=always
assert_eq "2" "$RC" "--compat=always without JQ_COMPAT_DIR exits 2"
assert_match 'JQ_COMPAT_DIR' "$OUT" "the message names the variable"
assert_eq "" "$(cat "$T/always.log")" "a usage error runs no stage"

fake_jq "$T/jq16" "jq-1.6"
OUT=$(JQ_COMPAT_DIR="$T/jq16" GATE_CI_DIR="$T/always/ci" bash "$GATE" --compat=always 2>&1); RC=$?
assert_eq "0" "$RC" "--compat=always with a jq 1.6 directory exits 0"
assert_eq "validate saw $(jq --version)
validate saw jq-1.6
versions ran" "$(cat "$T/always.log")" "the second validator run finds the old jq first on PATH"
assert_match 'compat +PASS' "$OUT" "the summary lists the compat stage"

fake_jq "$T/jq18" "jq-1.8.2"
: > "$T/always.log"
OUT=$(JQ_COMPAT_DIR="$T/jq18" GATE_CI_DIR="$T/always/ci" bash "$GATE" --compat=always 2>&1); RC=$?
assert_eq "2" "$RC" "a compat directory with another jq version exits 2"
assert_match 'jq 1\.6' "$OUT" "the message says that jq 1.6 is required"
assert_eq "" "$(cat "$T/always.log")" "the version guard runs before any stage"

make_fixture failing
OUT=$(STUB_VALIDATE_FAILS=1 GATE_CI_DIR="$T/failing/ci" bash "$GATE" --compat=never 2>&1); RC=$?
assert_eq "1" "$RC" "a failing validator makes the gate exit 1"
assert_match 'validate +FAIL' "$OUT" "the summary marks the failed stage"
assert_match 'versions ran' "$(cat "$T/failing.log")" "later stages still run after a failure"

bash "$GATE" --bogus >/dev/null 2>&1; assert_eq "2" "$?" "an unknown flag exits 2"
bash "$GATE" --compat=sometimes >/dev/null 2>&1; assert_eq "2" "$?" "an unknown compat mode exits 2"

# --- selftests: every ci/test/*-test.sh, as CI runs them ------------------------

assert_match 'selftests +skipped +\(no ci/test/\*-test\.sh\)$' "$OUT_NEVER" \
  "with no self-test directory, the summary says that selftests was skipped"

make_fixture selftests
mkdir -p "$T/selftests/ci/test"
printf '#!/usr/bin/env bash\necho "a ran" >> "%s"\nexit 1\n' "$T/selftests.log" > "$T/selftests/ci/test/a-test.sh"
printf '#!/usr/bin/env bash\necho "b ran" >> "%s"\n' "$T/selftests.log" > "$T/selftests/ci/test/b-test.sh"
printf '#!/usr/bin/env bash\necho "not a self-test" >> "%s"\n' "$T/selftests.log" > "$T/selftests/ci/test/helper.sh"
run_gate selftests --compat=never
assert_eq "1" "$RC" "a failing self-test fails the gate"
assert_match 'selftests +FAIL +[0-9]+s' "$OUT" "the summary marks the selftests stage as failed"
assert_eq "validate saw $(jq --version)
a ran
b ran
versions ran" "$(cat "$T/selftests.log")" \
  "every *-test.sh runs after a failure, a file without that suffix does not, and the version check still follows"

printf '#!/usr/bin/env bash\necho "a ran" >> "%s"\n' "$T/selftests.log" > "$T/selftests/ci/test/a-test.sh"
run_gate selftests --compat=never
assert_eq "0" "$RC" "the gate exits 0 when every self-test passes"
assert_match 'selftests +PASS +[0-9]+s' "$OUT" "the summary lists the selftests stage with its seconds"

# --- auto: the changed files decide --------------------------------------------

make_fixture auto
echo "more" >> "$T/auto/README.md"
OUT=$(JQ_COMPAT_DIR="$T/jq16" GATE_CI_DIR="$T/auto/ci" bash "$GATE" 2>&1); RC=$?
assert_eq "0" "$RC" "auto exits 0 for a documents-only change"
assert_match 'compat +skipped' "$OUT" "auto skips compat when only a document changed"
assert_eq "validate saw $(jq --version)
versions ran" "$(cat "$T/auto.log")" "auto runs one validator pass for a documents-only change"

: > "$T/auto.log"
echo 'echo hi' > "$T/auto/new-script.sh"
OUT=$(JQ_COMPAT_DIR="$T/jq16" GATE_CI_DIR="$T/auto/ci" bash "$GATE" 2>&1); RC=$?
assert_eq "0" "$RC" "auto exits 0 when compat runs"
assert_match 'compat +PASS' "$OUT" "auto runs compat when an untracked shell script exists"

# Commit the script and restore the document, so the tree is clean. With no origin,
# a clean tree changes nothing, and the pass is skipped. Then edit the tracked script.
git -C "$T/auto" add new-script.sh
git -C "$T/auto" -c user.name=t -c user.email=t@t commit -q -m script
git -C "$T/auto" checkout -q README.md
OUT=$(JQ_COMPAT_DIR="$T/jq16" GATE_CI_DIR="$T/auto/ci" bash "$GATE" 2>&1); RC=$?
assert_match 'compat +skipped' "$OUT" "auto skips compat on a clean tree"
echo 'echo again' >> "$T/auto/new-script.sh"
OUT=$(JQ_COMPAT_DIR="$T/jq16" GATE_CI_DIR="$T/auto/ci" bash "$GATE" 2>&1); RC=$?
assert_match 'compat +PASS' "$OUT" "auto runs compat when a tracked shell script has an uncommitted edit"

: > "$T/auto.log"
OUT=$(env -u JQ_COMPAT_DIR GATE_CI_DIR="$T/auto/ci" bash "$GATE" 2>&1); RC=$?
assert_eq "0" "$RC" "auto without JQ_COMPAT_DIR does not fail the gate"
assert_match 'compat +NOT RUN +a changed file holds jq code' "$OUT" "auto says loudly that a needed compat pass did not run, and why"
assert_match 'JQ_COMPAT_DIR' "$OUT" "the notice tells how to run it"

# --- mods: validate and test every plugin that declares hook modules -----------

assert_match 'mods +skipped +\(no plugin declares modules\)$' "$OUT_NEVER" \
  "with no plugin that declares modules, the summary says that mods was skipped"

# make_claude DIR LOG: a claude stub that logs its arguments. A failing "plugin test"
# needs STUB_CLAUDE_TEST_FAILS to be set.
make_claude() {
  mkdir -p "$1"
  cat > "$1/claude" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$2"
if [ "\$1 \$2" = "plugin test" ] && [ -n "\${STUB_CLAUDE_TEST_FAILS:-}" ]; then exit 1; fi
exit 0
STUB
  chmod +x "$1/claude"
}

make_fixture mods
mkdir -p "$T/mods/plugins/withmods/hooks" "$T/mods/plugins/plain/hooks"
echo '{"modules":["./register.ts"],"hooks":{}}' > "$T/mods/plugins/withmods/hooks/hooks.json"
echo '{"hooks":{}}' > "$T/mods/plugins/plain/hooks/hooks.json"
make_claude "$T/claudebin" "$T/claude.log"
: > "$T/claude.log"
OUT=$(PATH="$T/claudebin:$PATH" GATE_CI_DIR="$T/mods/ci" bash "$GATE" --compat=never 2>&1); RC=$?
assert_eq "0" "$RC" "the gate exits 0 when the mod checks pass"
assert_eq "plugin validate $T/mods/plugins/withmods
plugin test $T/mods/plugins/withmods" "$(cat "$T/claude.log")" \
  "mods stage runs validate and test for a plugin that declares modules"
assert_eq "0" "$(grep -c 'plain' "$T/claude.log")" "mods stage skips a plugin without modules"
assert_match 'mods +PASS +[0-9]+s' "$OUT" "the summary lists the mods stage with its seconds"

# A bare PATH holds jq, because the stages need it, and no claude.
mkdir -p "$T/nobin"
ln -sf "$(command -v jq)" "$T/nobin/jq"
OUT=$(PATH="$T/nobin:/usr/bin:/bin" GATE_CI_DIR="$T/mods/ci" bash "$GATE" --compat=never 2>&1); RC=$?
assert_eq "0" "$RC" "mods stage does not fail the gate when claude is missing"
assert_match 'mods +NOT RUN +claude is not on PATH' "$OUT" "mods stage says loudly that it did not run, and why"

: > "$T/mods.log"
OUT=$(STUB_CLAUDE_TEST_FAILS=1 PATH="$T/claudebin:$PATH" GATE_CI_DIR="$T/mods/ci" bash "$GATE" --compat=never 2>&1); RC=$?
assert_eq "1" "$RC" "a failing claude plugin test fails the gate"
assert_match 'mods +FAIL' "$OUT" "the summary marks the mods stage as failed"
assert_match 'versions ran' "$(cat "$T/mods.log")" "the version check still runs after a mods failure"

# --- --changed: run the tests of the plugins that the change touches -----------

make_fixture changed
mkdir -p "$T/changed/plugins/p1/scripts/tests" "$T/changed/plugins/p1/skills/a" "$T/changed/plugins/p2/scripts/tests" "$T/changed/ci/test"
touch "$T/changed/plugins/p1/scripts/tests/x-test.sh" "$T/changed/plugins/p2/scripts/tests/y-test.sh"
echo "skill" > "$T/changed/plugins/p1/skills/a/SKILL.md"
printf '#!/usr/bin/env bash\necho "selftest ran" >> "%s"\n' "$T/changed.log" > "$T/changed/ci/test/s-test.sh"
git -C "$T/changed" add -A
git -C "$T/changed" -c user.name=t -c user.email=t@t commit -q -m plugins
: > "$T/changed.log"

echo "edit" >> "$T/changed/plugins/p1/skills/a/SKILL.md"
run_gate changed --compat=never --changed
assert_eq "0" "$RC" "--changed exits 0 when the stages pass"
assert_match 'only: p1/scripts/tests/x-test.sh $' "$(cat "$T/changed.log")" \
  "a skill edit in p1 runs the test files of p1 and no others"
assert_match 'selftests +skipped +\(--changed: no ci/ file changed\)' "$OUT" "--changed skips the self-tests when no ci/ file changed"
assert_match 'versions ran' "$(cat "$T/changed.log")" "--changed still runs the version check"
assert_match 'PARTIAL' "$OUT" "the summary says that the run was partial"
git -C "$T/changed" checkout -q .

: > "$T/changed.log"
echo "more" >> "$T/changed/README.md"
run_gate changed --compat=never --changed
assert_match 'only: $' "$(cat "$T/changed.log")" "a change outside plugins/ and ci/ selects no test file"
git -C "$T/changed" checkout -q .

: > "$T/changed.log"
echo "# edit" >> "$T/changed/ci/check-version-bumps.sh"
run_gate changed --compat=never --changed
assert_eq "0" "$(grep -c '^only:' "$T/changed.log")" "a ci/ change runs every test file"
assert_match 'selftest ran' "$(cat "$T/changed.log")" "a ci/ change runs the self-tests"
git -C "$T/changed" checkout -q .

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
