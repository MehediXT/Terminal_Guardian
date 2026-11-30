#!/usr/bin/env bash
# Prompt templates for the optional local AI assistant (Phase 7).

if [[ -n "${_TG_AI_PROMPTS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_AI_PROMPTS_LOADED=1

tg_ai_prompt_system_guard() {
    printf '%s' "You are Terminal Guardian's local productivity assistant. Provide concise, read-only advice. Never suggest executing unverified commands."
}
