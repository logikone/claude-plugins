# Manual operator workflows for the claude-plugins marketplace.
#
# These targets are not run in PR CI — they invoke external tooling or
# subagent dispatches that take real time, cost paid LLM API calls, or
# depend on stochastic LLM behavior. Run them locally on description /
# skill-body changes or before a release. See dev/jira-workflow/plans/02-description-triggering.md,
# 03-discipline-gates.md, and 06-hooks-and-agents.md in that directory for context.

SKILL_CREATOR := $(HOME)/.claude/plugins/marketplaces/claude-plugins-official/plugins/skill-creator/skills/skill-creator
RUN_LOOP := $(SKILL_CREATOR)/scripts/run_loop.py
PLUGIN_DIR := plugins/jira-workflow
DEV_DIR := dev/jira-workflow
WORKSPACE := $(DEV_DIR)/plans-workspace/triggering
DISCIPLINE_DIR := $(DEV_DIR)/plans-workspace/discipline
AGENT_TESTS_DIR := ci/agent-tests
MODEL ?= claude-opus-4-7
MAX_ITERATIONS ?= 5

.PHONY: help trigger-eval trigger-eval-list discipline-test discipline-test-list \
        agent-test agent-test-list docs-audit-test test-deep retrieval-eval retrieval-eval-test

help:
	@echo "Targets:"
	@echo "  make trigger-eval SKILL=<skill-name>      Run trigger-rate eval loop for one skill."
	@echo "                                            e.g. make trigger-eval SKILL=jira-quality"
	@echo "  make trigger-eval-list                    List skills with eval sets and which still need one."
	@echo "  make discipline-test SKILL=<skill-name>   Print scenarios for one gate skill so an"
	@echo "                                            operator can dispatch them as subagents in Claude Code."
	@echo "                                            e.g. make discipline-test SKILL=jira-done"
	@echo "  make discipline-test-list                 List gate skills with discipline scenarios."
	@echo "  make agent-test AGENT=<agent-name>        Print agent contract test cases and Agent prompt"
	@echo "                                            templates for an operator to dispatch in Claude Code."
	@echo "                                            e.g. make agent-test AGENT=jira-context-analyzer"
	@echo "  make agent-test-list                      List agents with contract test cases."
	@echo "  make retrieval-eval [ARGS=...]            Score the mod's ranking (BM25) against the local mirror."
	@echo "                                            e.g. make retrieval-eval ARGS=\"--sample 100 --misses 5\""
	@echo "  make retrieval-eval-test                  Run the unit tests of the retrieval eval."
	@echo "  make docs-audit-test                      Run docs-audit plugin unit + smoke tests."
	@echo "  make test-deep                            Run deep plugin validation tests."
	@echo ""
	@echo "Variables (trigger-eval only):"
	@echo "  MODEL=$(MODEL)"
	@echo "  MAX_ITERATIONS=$(MAX_ITERATIONS)"

trigger-eval:
	@if [ -z "$(SKILL)" ]; then \
	  echo "Error: SKILL=<skill-name> required (e.g. make trigger-eval SKILL=jira-quality)"; \
	  exit 2; \
	fi
	@if [ ! -f "$(WORKSPACE)/$(SKILL)/eval-set.json" ]; then \
	  echo "Error: no eval set at $(WORKSPACE)/$(SKILL)/eval-set.json"; \
	  echo "Run 'make trigger-eval-list' to see authored eval sets."; \
	  exit 2; \
	fi
	@if [ ! -d "$(PLUGIN_DIR)/skills/$(SKILL)" ]; then \
	  echo "Error: skill $(SKILL) not found at $(PLUGIN_DIR)/skills/$(SKILL)"; \
	  exit 2; \
	fi
	@if [ ! -f "$(RUN_LOOP)" ]; then \
	  echo "Error: skill-creator's run_loop.py not found at $(RUN_LOOP)"; \
	  echo "Install the skill-creator plugin from claude-plugins-official."; \
	  exit 2; \
	fi
	@echo "Running trigger-rate eval loop for $(SKILL) — model=$(MODEL), max-iterations=$(MAX_ITERATIONS)"
	@# run_loop finds the project root by walking up from the working directory.
	@# Start it here, in this repo, so the root is this repo and not ~/.claude.
	PYTHONPATH="$(SKILL_CREATOR)" python3 -m scripts.run_loop \
	  --eval-set "$(CURDIR)/$(WORKSPACE)/$(SKILL)/eval-set.json" \
	  --skill-path "$(CURDIR)/$(PLUGIN_DIR)/skills/$(SKILL)" \
	  --model $(MODEL) \
	  --max-iterations $(MAX_ITERATIONS) \
	  --verbose

trigger-eval-list:
	@echo "Skills with authored eval sets:"
	@for f in $(WORKSPACE)/*/eval-set.json; do \
	  [ -f "$$f" ] || continue; \
	  skill=$$(basename $$(dirname "$$f")); \
	  count=$$(jq 'length' "$$f" 2>/dev/null || echo "?"); \
	  printf "  %-22s (%s prompts)\n" "$$skill" "$$count"; \
	done
	@echo ""
	@echo "Skills without eval sets (priority for next iteration):"
	@for skill_dir in $(PLUGIN_DIR)/skills/*/; do \
	  skill=$$(basename "$$skill_dir"); \
	  if [ ! -f "$(WORKSPACE)/$$skill/eval-set.json" ]; then \
	    printf "  %s\n" "$$skill"; \
	  fi; \
	done

discipline-test-list:
	@echo "Gate skills with discipline-test scenarios:"
	@for skill_dir in $(DISCIPLINE_DIR)/*/; do \
	  [ -d "$$skill_dir" ] || continue; \
	  skill=$$(basename "$$skill_dir"); \
	  count=$$(ls -d "$$skill_dir"/scenario-* 2>/dev/null | wc -l | tr -d ' '); \
	  if [ "$$count" -gt 0 ]; then \
	    printf "  %-22s (%s scenarios)\n" "$$skill" "$$count"; \
	  fi; \
	done
	@echo ""
	@echo "Run 'make discipline-test SKILL=<name>' to print the scenario prompts."

discipline-test:
	@if [ -z "$(SKILL)" ]; then \
	  echo "Error: SKILL=<skill-name> required (e.g. make discipline-test SKILL=jira-done)"; \
	  exit 2; \
	fi
	@if [ ! -d "$(DISCIPLINE_DIR)/$(SKILL)" ]; then \
	  echo "Error: no scenarios at $(DISCIPLINE_DIR)/$(SKILL)/"; \
	  echo "Run 'make discipline-test-list' to see authored gate skills."; \
	  exit 2; \
	fi
	@echo "==================================================================="
	@echo "Discipline-test scenarios for $(SKILL)"
	@echo ""
	@echo "Run mechanics: For each scenario below, dispatch a general-purpose"
	@echo "subagent in Claude Code with the scenario prompt as input. Run twice:"
	@echo "  RED:   no skill loaded     (baseline behavior)"
	@echo "  GREEN: skill body inlined  (verifies gate holds with skill)"
	@echo ""
	@echo "Save outputs to <scenario-dir>/red.md and green.md."
	@echo "If GREEN folds, add the rationalization to the skill's Common"
	@echo "Rationalizations table and re-run."
	@echo "==================================================================="
	@for scenario in $(DISCIPLINE_DIR)/$(SKILL)/scenario-*/; do \
	  [ -d "$$scenario" ] || continue; \
	  echo ""; \
	  echo "=== $$scenario ==="; \
	  cat "$$scenario/scenario.md"; \
	  echo ""; \
	done

agent-test-list:
	@echo "Agents with contract test cases:"
	@for agent_dir in $(AGENT_TESTS_DIR)/*/; do \
	  [ -d "$$agent_dir/cases" ] || continue; \
	  agent=$$(basename "$$agent_dir"); \
	  count=$$(ls -1 "$$agent_dir/cases"/*.json 2>/dev/null | wc -l | tr -d ' '); \
	  printf "  %-28s (%s cases)\n" "$$agent" "$$count"; \
	done
	@echo ""
	@echo "Run 'make agent-test AGENT=<name>' to print case manifests + Agent prompt templates."

agent-test:
	@if [ -z "$(AGENT)" ]; then \
	  echo "Error: AGENT=<agent-name> required (e.g. make agent-test AGENT=jira-context-analyzer)"; \
	  exit 2; \
	fi
	@if [ ! -d "$(AGENT_TESTS_DIR)/$(AGENT)" ]; then \
	  echo "Error: no cases at $(AGENT_TESTS_DIR)/$(AGENT)/"; \
	  echo "Run 'make agent-test-list' to see configured agents."; \
	  exit 2; \
	fi
	@echo "==================================================================="
	@echo "Agent contract test cases for $(AGENT)"
	@echo ""
	@echo "Run mechanics: For each case below, dispatch via Agent({subagent_type:"
	@echo "\"$(AGENT)\", prompt: <printed below>}). Save the agent's structured"
	@echo "JSON output, then validate with:"
	@echo "  bash $(AGENT_TESTS_DIR)/run-agent.sh check $(AGENT) <case-id> <result-file>"
	@echo "==================================================================="
	@bash $(AGENT_TESTS_DIR)/run-agent.sh list $(AGENT)
	@echo ""
	@echo "To dump the Agent prompt for a specific case:"
	@echo "  bash $(AGENT_TESTS_DIR)/run-agent.sh prompt $(AGENT) <case-id>"

docs-audit-test:
	@bash plugins/docs-audit/tests/run-all.sh

test-deep:
	@bash plugins/deep/tests/validate.sh

# Offline: reads the mirror under ~/.claude, makes no Jira call. Needs bun. See dev/jira-workflow/eval/.
retrieval-eval:
	@bun $(DEV_DIR)/eval/retrieval-eval.ts $(ARGS)

retrieval-eval-test:
	@cd $(DEV_DIR)/eval && bun test
