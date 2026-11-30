#!/usr/bin/env bash
# Local Ollama HTTP API client using curl and jq (Phase 7).
# Security: Never execute or eval model output; communicate only with local Ollama.

if [[ -n "${_TG_AI_OLLAMA_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_AI_OLLAMA_LOADED=1

tg_ollama_is_available() {
    tg_require_cmd curl >/dev/null 2>&1 || return 1
    curl -fsS --max-time 2 "${TG_OLLAMA_HOST%/}/api/tags" >/dev/null 2>&1
}
