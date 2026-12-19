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

# Resolve the model to use into TG_AI_MODEL: the configured one when it is
# installed, otherwise the first installed model (with a warning).
tg_ollama_pick_model() {
    TG_AI_MODEL="${TG_OLLAMA_MODEL:-}"
    local installed
    installed="$(tg_ollama_list_models)"
    if [[ -n "$TG_AI_MODEL" && -n "$installed" ]] \
        && ! grep -qxF -e "$TG_AI_MODEL" -e "${TG_AI_MODEL}:latest" <<< "$installed"; then
        tg_log_warn "Configured model '$TG_AI_MODEL' is not installed; using '$(head -n 1 <<< "$installed")'. Run: ollama pull $TG_AI_MODEL"
        TG_AI_MODEL=""
    fi
    if [[ -z "$TG_AI_MODEL" ]]; then
        TG_AI_MODEL="$(head -n 1 <<< "$installed")"
    fi
    if [[ -z "$TG_AI_MODEL" ]]; then
        tg_log_error "No Ollama model installed. Pull one first, e.g.: ollama pull lfm3:1.7b"
        return "$TG_EXIT_DEPENDENCY"
    fi
}

# Stream a chat completion to stdout.
#   tg_ollama_chat <messages_json_array>
# The full reply text is also stored in TG_AI_LAST_REPLY.
tg_ollama_chat() {
    local messages="$1"
    local payload reply_file rc=0
    payload="$(jq -cn --arg m "$TG_AI_MODEL" --argjson msgs "$messages" --arg k "${TG_OLLAMA_KEEP_ALIVE:-5m}" \
        '{model: $m, messages: $msgs, stream: true, keep_alive: ($k | if test("^-?[0-9]+$") then tonumber else . end), options: {temperature: 0.4}}')" || return "$TG_EXIT_ERROR"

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
    payload="$(jq -cn --arg m "$TG_AI_MODEL" --arg s "$system_prompt" --arg p "$user_prompt" --arg k "${TG_OLLAMA_KEEP_ALIVE:-5m}" \
        '{model: $m, stream: false, keep_alive: ($k | if test("^-?[0-9]+$") then tonumber else . end), messages: [{role: "system", content: $s}, {role: "user", content: $p}]}')" || return 1
    curl -fsS --max-time "$max_time" -H 'Content-Type: application/json' \
        --data-binary @- "$(_tg_ollama_base)/api/chat" <<< "$payload" 2>/dev/null \
        | jq -r '.message.content // empty' 2>/dev/null
}

# Streaming helper writing unbuffered reply chunks to stdout.
tg_ollama_ask_stream() {
    local system_prompt="$1" user_prompt="$2" max_time="${3:-120}"
    local payload
    payload="$(jq -cn --arg m "$TG_AI_MODEL" --arg s "$system_prompt" --arg p "$user_prompt" --arg k "${TG_OLLAMA_KEEP_ALIVE:-5m}" \
        '{model: $m, stream: true, keep_alive: ($k | if test("^-?[0-9]+$") then tonumber else . end), messages: [{role: "system", content: $s}, {role: "user", content: $p}]}')" || return 1
    curl -fsSN --max-time "$max_time" -H 'Content-Type: application/json' \
        --data-binary @- "$(_tg_ollama_base)/api/chat" <<< "$payload" 2>/dev/null \
        | jq --unbuffered -rj 'if .error then ("\n[error] " + .error) else (.message.content // empty) end' 2>/dev/null
}

# ---------------------------------------------------------------------------
# Model memory management (load / unload / ps) and the Ollama server
# ---------------------------------------------------------------------------

# Models currently loaded in memory, one per line: name<TAB>size_bytes<TAB>until
tg_ollama_loaded() {
    curl -fsS --max-time 3 "$(_tg_ollama_base)/api/ps" 2>/dev/null \
        | jq -r '.models[]? | [.name, (.size // 0 | tostring), (.expires_at // "")] | @tsv' 2>/dev/null
}

# Human-readable size from bytes (e.g. 4.7 GB).
_tg_ollama_human_size() {
    awk -v b="${1:-0}" 'BEGIN {
        if (b >= 1073741824) printf "%.1f GB", b / 1073741824;
        else if (b >= 1048576) printf "%.0f MB", b / 1048576;
        else printf "%d B", b }'
}

# Load a model into memory and keep it there for keep_alive (default
# TG_OLLAMA_KEEP_ALIVE, else 5m). An empty prompt only loads the weights.
#   tg_ollama_load <model> [keep_alive]
tg_ollama_load() {
    local model="$1" keep="${2:-${TG_OLLAMA_KEEP_ALIVE:-5m}}"
    local payload
    payload="$(jq -cn --arg m "$model" --arg k "$keep" '{model: $m, keep_alive: ($k | if test("^-?[0-9]+$") then tonumber else . end)}')" || return "$TG_EXIT_ERROR"
    curl -fsS --max-time "${TG_OLLAMA_TIMEOUT:-120}" -H 'Content-Type: application/json' \
        -d "$payload" "$(_tg_ollama_base)/api/generate" >/dev/null 2>&1
}

# Unload a model from memory right away (keep_alive 0).
tg_ollama_unload() {
    local model="$1" payload
    payload="$(jq -cn --arg m "$model" '{model: $m, keep_alive: 0}')" || return "$TG_EXIT_ERROR"
    curl -fsS --max-time 30 -H 'Content-Type: application/json' \
        -d "$payload" "$(_tg_ollama_base)/api/generate" >/dev/null 2>&1
}

# Unload every loaded model; prints the names it unloaded.
tg_ollama_unload_all() {
    local name _size _until rc=0
    while IFS=$'\t' read -r name _size _until; do
        [[ -z "$name" ]] && continue
        if tg_ollama_unload "$name"; then
            printf '%s\n' "$name"
        else
            rc=1
        fi
    done < <(tg_ollama_loaded)
    return "$rc"
}

# How the Ollama server is managed here: system | user | none
_tg_ollama_service_scope() {
    if command -v systemctl >/dev/null 2>&1; then
        if systemctl list-unit-files ollama.service --no-legend 2>/dev/null | grep -q '^ollama\.service'; then
            printf 'system'
            return 0
        fi
        if systemctl --user list-unit-files ollama.service --no-legend 2>/dev/null | grep -q '^ollama\.service'; then
            printf 'user'
            return 0
        fi
    fi
    printf 'none'
}

#   tg_ollama_server <start|stop|status|restart>
tg_ollama_server() {
    local action="${1:-status}" scope
    scope="$(_tg_ollama_service_scope)"
    case "$action" in
        status)
            if tg_ollama_is_available; then
                printf 'Ollama server: running at %s (service: %s)\n' "$(_tg_ollama_base)" "$scope"
            else
                printf 'Ollama server: stopped (service: %s)\n' "$scope"
            fi
            return 0
            ;;
        start|stop|restart) ;;
        *)
            tg_log_error "Usage: tg ai server <start|stop|restart|status>"
            return "$TG_EXIT_USAGE"
            ;;
    esac

    case "$scope" in
        system)
            printf 'Running: sudo systemctl %s ollama\n' "$action"
            sudo systemctl "$action" ollama || return "$TG_EXIT_ERROR"
            ;;
        user)
            systemctl --user "$action" ollama || return "$TG_EXIT_ERROR"
            ;;
        none)
            tg_require_cmd ollama || return $?
            if [[ "$action" != "start" ]]; then
                pkill -u "$(id -u)" -f '^ollama serve' 2>/dev/null || true
            fi
            if [[ "$action" != "stop" ]]; then
                local log_dir="${TG_STATE_DIR:-$HOME/.local/state/terminal-guardian}"
                mkdir -p "$log_dir"
                nohup ollama serve >>"$log_dir/ollama.log" 2>&1 &
                disown 2>/dev/null || true
            fi
            ;;
    esac

    if [[ "$action" != "stop" ]]; then
        local i
        for (( i = 0; i < 20; i++ )); do
            tg_ollama_is_available && break
            sleep 0.5
        done
    fi
    tg_ollama_server status
}
