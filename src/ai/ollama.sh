#!/usr/bin/env bash
# Local Ollama HTTP API client using curl and jq.
# Security: model output is only ever printed, never executed or eval'ed, and by
# default requests go only to a loopback Ollama host so data stays on this machine.

if [[ -n "${_TG_AI_OLLAMA_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_AI_OLLAMA_LOADED=1

_tg_ollama_base() {
    printf '%s' "${TG_OLLAMA_HOST%/}"
}

# Refuse non-loopback hosts unless TG_OLLAMA_ALLOW_REMOTE=true.
tg_ollama_check_host() {
    local host="${TG_OLLAMA_HOST:-}"
    if [[ ! "$host" =~ ^https?://([^/:]+|\[[0-9a-fA-F:]+\])(:[0-9]+)?/?$ ]]; then
        tg_log_error "Invalid TG_OLLAMA_HOST '$host': expected e.g. http://127.0.0.1:11434"
        return "$TG_EXIT_VALIDATION"
    fi
    local name="${BASH_REMATCH[1]}"
    case "$name" in
        localhost|127.*|"[::1]") return 0 ;;
    esac
    if [[ "${TG_OLLAMA_ALLOW_REMOTE:-false}" == "true" ]]; then
        return 0
    fi
    tg_log_error "TG_OLLAMA_HOST '$host' is not a local address. Set TG_OLLAMA_ALLOW_REMOTE=true to allow sending your task data to it."
    return "$TG_EXIT_VALIDATION"
}

tg_ollama_require() {
    tg_require_cmd curl || return $?
    tg_require_cmd jq || return $?
    tg_ollama_check_host || return $?
    if ! tg_ollama_is_available; then
        tg_log_error "Ollama is not reachable at $(_tg_ollama_base). Start it with 'ollama serve' (install: https://ollama.com)."
        return "$TG_EXIT_DEPENDENCY"
    fi
}

tg_ollama_is_available() {
    command -v curl >/dev/null 2>&1 || return 1
    curl -fsS --max-time 2 "$(_tg_ollama_base)/api/tags" >/dev/null 2>&1
}

tg_ollama_list_models() {
    curl -fsS --max-time 3 "$(_tg_ollama_base)/api/tags" 2>/dev/null | jq -r '.models[]?.name' 2>/dev/null
}

# Resolve the model to use into TG_AI_MODEL (configured one, else the first installed).
tg_ollama_pick_model() {
    TG_AI_MODEL="${TG_OLLAMA_MODEL:-}"
    if [[ -z "$TG_AI_MODEL" ]]; then
        TG_AI_MODEL="$(tg_ollama_list_models | head -n 1)"
    fi
    if [[ -z "$TG_AI_MODEL" ]]; then
        tg_log_error "No Ollama model installed. Pull one first, e.g.: ollama pull llama3.2"
        return "$TG_EXIT_DEPENDENCY"
    fi
}

# Stream a chat completion to stdout.
#   tg_ollama_chat <messages_json_array>
# The full reply text is also stored in TG_AI_LAST_REPLY.
tg_ollama_chat() {
    local messages="$1"
    local payload reply_file rc=0
    payload="$(jq -cn --arg m "$TG_AI_MODEL" --argjson msgs "$messages" \
        '{model: $m, messages: $msgs, stream: true, options: {temperature: 0.4}}')" || return "$TG_EXIT_ERROR"

    reply_file="$(mktemp)"
    curl -fsSN --max-time "${TG_OLLAMA_TIMEOUT:-120}" \
        -H 'Content-Type: application/json' \
        --data-binary @- "$(_tg_ollama_base)/api/chat" <<< "$payload" 2>/dev/null \
        | jq --unbuffered -rj 'if .error then ("\n[error] " + .error) else (.message.content // empty) end' \
        | tee "$reply_file" || rc=$?
    printf '\n'

    TG_AI_LAST_REPLY="$(<"$reply_file")"
    rm -f "$reply_file"
    if (( rc != 0 )) || [[ -z "$TG_AI_LAST_REPLY" ]]; then
        tg_log_error "No response from Ollama (model: $TG_AI_MODEL). Check 'ollama list' and TG_OLLAMA_TIMEOUT."
        return "$TG_EXIT_ERROR"
    fi
}

# Non-streaming helper returning the reply text on stdout (used by the dashboard).
tg_ollama_ask_quiet() {
    local system_prompt="$1" user_prompt="$2" max_time="${3:-60}"
    local payload
    payload="$(jq -cn --arg m "$TG_AI_MODEL" --arg s "$system_prompt" --arg p "$user_prompt" \
        '{model: $m, stream: false, messages: [{role: "system", content: $s}, {role: "user", content: $p}]}')" || return 1
    curl -fsS --max-time "$max_time" -H 'Content-Type: application/json' \
        --data-binary @- "$(_tg_ollama_base)/api/chat" <<< "$payload" 2>/dev/null \
        | jq -r '.message.content // empty' 2>/dev/null
}
