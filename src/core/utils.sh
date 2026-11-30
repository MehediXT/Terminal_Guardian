#!/usr/bin/env bash
# Core utility helpers and exit codes for Terminal Guardian.

if [[ -n "${_TG_CORE_UTILS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_UTILS_LOADED=1

readonly TG_VERSION="0.1.0"

# Standard exit codes
readonly TG_EXIT_OK=0
readonly TG_EXIT_ERROR=1
readonly TG_EXIT_USAGE=2
readonly TG_EXIT_VALIDATION=3
readonly TG_EXIT_DEPENDENCY=4
readonly TG_EXIT_DB=5

tg_require_cmd() {
    local cmd="$1"
    if ! command -v "$cmd" >/dev/null 2>&1; then
        tg_log_error "Required command not found: $cmd"
        return "$TG_EXIT_DEPENDENCY"
    fi
}

tg_print_hr() {
    printf '%s\n' "------------------------------------------------------------"
}

tg_trim() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

tg_confirm() {
    local prompt="${1:-Proceed?}"
    local reply
    read -r -p "$prompt [y/N]: " reply
    [[ "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]
}
