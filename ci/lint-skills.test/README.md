# lint-skills test fixtures

Each fixture under `fixtures/` is a broken SKILL.md or minimal plugin tree that
the linter must flag with a known message pattern. The driver at
`ci/test/lint-skills-test.sh` builds each fixture into a temporary plugin
layout and asserts both the exit code and the diagnostic substring.

Fixtures are intentionally tiny — one defect per fixture so failure messages
remain unambiguous.
