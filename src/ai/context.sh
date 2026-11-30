#!/usr/bin/env bash
# Minimal application context builder for local AI requests (Phase 7).

if [[ -n "${_TG_AI_CONTEXT_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_AI_CONTEXT_LOADED=1

tg_ai_build_context() {
    tg_log_warn "AI context builder is scheduled for Phase 7 (Local AI integration)."
    return "$TG_EXIT_OK"
}
