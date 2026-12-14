#!/usr/bin/env bash
# Core utility helpers and exit codes for Terminal Guardian.

if [[ -n "${_TG_CORE_UTILS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_UTILS_LOADED=1

readonly TG_VERSION="0.2.0"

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
        tg_log_error "$(_tg_cmd_install_hint "$cmd")"
        return "$TG_EXIT_DEPENDENCY"
    fi
}

# How to get a missing command, named by its package on common distros.
_tg_cmd_install_hint() {
    case "$1" in
        sqlite3)
            printf 'Install it: sudo apt install sqlite3  (Fedora/Arch/Alpine: package "sqlite"), or re-run install.sh' ;;
        psql)
            printf 'Install it: sudo apt install postgresql-client  (Fedora/Arch: "postgresql")' ;;
        notify-send)
            printf 'Install it: sudo apt install libnotify-bin  (Fedora/Arch: "libnotify")' ;;
        *)
            printf 'Install the "%s" package with your system package manager.' "$1" ;;
    esac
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
    local reply=""
    if [[ ! -t 0 ]]; then
        tg_log_error "Confirmation required but stdin is not a terminal; pass --yes to proceed."
        return 1
    fi
    read -r -p "$prompt [y/N]: " reply || return 1
    [[ "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]
}

tg_now_epoch() {
    local now
    printf -v now '%(%s)T' -1
    printf '%s' "$now"
}

# Human-readable duration from seconds: 3725 -> "1h 2m", 95 -> "1m 35s".
tg_format_duration() {
    local secs="${1:-0}"
    [[ "$secs" =~ ^-?[0-9]+$ ]] || secs=0
    (( secs < 0 )) && secs=0
    local h=$(( secs / 3600 )) m=$(( (secs % 3600) / 60 )) s=$(( secs % 60 ))
    if (( h > 0 )); then
        printf '%dh %dm' "$h" "$m"
    elif (( m > 0 )); then
        printf '%dm %ds' "$m" "$s"
    else
        printf '%ds' "$s"
    fi
}

# Initialise CLI colour codes (respects NO_COLOR and non-tty output).
tg_cli_colors() {
    if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
        C_RST=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[38;5;250m'
        C_RED=$'\033[1;31m'; C_GREEN=$'\033[1;32m'; C_YELLOW=$'\033[1;33m'; C_CYAN=$'\033[1;36m'
    else
        C_RST=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""; C_YELLOW=""; C_CYAN=""
    fi
}

# Text progress bar: tg_bar <percent> [width] -> "[#########-----------]"
tg_bar() {
    local pct="${1%%.*}" width="${2:-20}"
    [[ "$pct" =~ ^[0-9]+$ ]] || pct=0
    (( pct > 100 )) && pct=100
    local filled=$(( (pct * width + 50) / 100 ))
    local fill="" empty="" i
    for (( i = 0; i < filled; i++ )); do fill+="#"; done
    for (( i = filled; i < width; i++ )); do empty+="-"; done
    local color=""
    if [[ -n "${C_RST:-}" ]]; then
        color="$C_GREEN"
        (( pct >= 60 )) && color="$C_YELLOW"
        (( pct >= 85 )) && color="$C_RED"
    fi
    printf '[%s%s%s%s]' "$color" "$fill" "${C_RST:-}" "$empty"
}

# Escape a string for inclusion in a JSON string literal (no jq required).
tg_json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}
