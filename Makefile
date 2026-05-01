# Manual operator workflows for the claude-plugins marketplace.
#
# These targets are not run in PR CI — they invoke external tooling
# (skill-creator's run_loop.py) that makes paid LLM API calls and takes
# minutes per skill. Run them locally on description changes or quarterly
# to detect drift. See plans/02-description-triggering.md for context.

SKILL_CREATOR := $(HOME)/.claude/plugins/marketplaces/claude-plugins-official/plugins/skill-creator/skills/skill-creator
RUN_LOOP := $(SKILL_CREATOR)/scripts/run_loop.py
PLUGIN_DIR := plugins/jira-workflow
WORKSPACE := plans-workspace/triggering
MODEL ?= claude-opus-4-7
MAX_ITERATIONS ?= 5

.PHONY: trigger-eval trigger-eval-list help

help:
	@echo "Targets:"
	@echo "  make trigger-eval SKILL=<skill-name>   Run trigger-rate eval loop for one skill."
	@echo "                                         e.g. make trigger-eval SKILL=jira-quality"
	@echo "  make trigger-eval-list                 List skills with eval sets and which still need one."
	@echo ""
	@echo "Variables:"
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
	cd $(SKILL_CREATOR) && python3 -m scripts.run_loop \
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
