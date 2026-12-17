SHELL := /usr/bin/env bash
PREFIX ?= $(HOME)/.local
BIN_DIR ?= $(PREFIX)/bin

.PHONY: help lint syntax test check check-deps install uninstall

help:
	@echo "Terminal Guardian - Makefile targets"
	@echo "  make check       Run syntax, lint, and test suite (matches CI)"
	@echo "  make lint        Run ShellCheck on all bash scripts"
	@echo "  make syntax      Parse-check all bash scripts with bash -n"
	@echo "  make test        Run Bats test suite"
	@echo "  make check-deps  Check required runtime and dev dependencies"
	@echo "  make install     Install Terminal Guardian for current user"
	@echo "  make uninstall   Uninstall Terminal Guardian for current user"

lint:
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck -x bin/tg install.sh uninstall.sh src/*/*.sh tests/test_helper.bash && \
		shellcheck -s bash completions/tg.bash; \
	else \
		echo "shellcheck is not installed; skipping lint." >&2; \
		exit 1; \
	fi

syntax:
	@for f in bin/tg install.sh uninstall.sh src/*/*.sh tests/test_helper.bash completions/tg.bash; do \
		bash -n "$$f" || exit 1; \
	done; \
	if command -v zsh >/dev/null 2>&1; then zsh -n completions/_tg || exit 1; fi; \
	echo "All scripts parse cleanly."

test:
	@if command -v bats >/dev/null 2>&1; then \
		bats tests/; \
	else \
		echo "bats is not installed; install bats-core to run tests/." >&2; \
		exit 1; \
	fi

check: syntax lint test

check-deps:
	@for cmd in bash sqlite3 psql jq curl notify-send; do \
		if command -v "$$cmd" >/dev/null 2>&1; then \
			echo "[OK] $$cmd -> $$(command -v "$$cmd")"; \
		else \
			echo "[MISSING] $$cmd"; \
		fi; \
	done
	@for cmd in shellcheck bats ollama python3 zsh; do \
		if command -v "$$cmd" >/dev/null 2>&1; then \
			echo "[OPTIONAL OK] $$cmd -> $$(command -v "$$cmd")"; \
		else \
			echo "[OPTIONAL MISSING] $$cmd"; \
		fi; \
	done

install:
	@./install.sh

uninstall:
	@./uninstall.sh
