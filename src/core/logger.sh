#!/usr/bin/env bash
# Structured logging utilities for Terminal Guardian.

if [[ -n "${_TG_CORE_LOGGER_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_LOGGER_LOADED=1

TG_LOG_LEVEL="${TG_LOG_LEVEL:-info}"
TG_LOG_FILE="${TG_LOG_FILE:-}"

_tg_log_level_num() {
    case "${1,,}" in
        debug) printf '0' ;;
        info)  printf '1' ;;
        warn)  printf '2' ;;
        error) printf '3' ;;
        *)     printf '1' ;;
    esac
}

_tg_log_write() {
    local level="$1"
    local message="$2"
    local configured_num current_num timestamp line

    configured_num="$(_tg_log_level_num "$TG_LOG_LEVEL")"
    current_num="$(_tg_log_level_num "$level")"
    if (( current_num < configured_num )); then
        return 0
    fi

    timestamp="$(date '+%Y-%m-%dT%H:%M:%S%z')"
    line="[$timestamp] [${level^^}] $message"

    if [[ "$level" == "warn" || "$level" == "error" ]]; then
        printf '%s\n' "$line" >&2
    elif [[ "${TG_LOG_TO_STDOUT:-false}" == "true" ]]; then
        printf '%s\n' "$line"
    fi

    if [[ -n "$TG_LOG_FILE" ]]; then
        local log_dir
        log_dir="$(dirname "$TG_LOG_FILE")"
        mkdir -p "$log_dir"
        printf '%s\n' "$line" >> "$TG_LOG_FILE"
    fi
}

tg_log_debug() { _tg_log_write "debug" "$1"; }
tg_log_info()  { _tg_log_write "info" "$1"; }
tg_log_warn()  { _tg_log_write "warn" "$1"; }
tg_log_error() { _tg_log_write "error" "$1"; }
