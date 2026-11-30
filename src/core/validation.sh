#!/usr/bin/env bash
# Input validation helpers for Terminal Guardian.

if [[ -n "${_TG_CORE_VALIDATION_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_VALIDATION_LOADED=1

tg_validate_positive_int() {
    local value="$1"
    local field="${2:-value}"

    if [[ ! "$value" =~ ^[1-9][0-9]*$ ]]; then
        tg_log_error "Invalid $field '$value': must be a positive integer."
        return "$TG_EXIT_VALIDATION"
    fi
}

tg_validate_non_empty() {
    local value="$1"
    local field="${2:-value}"
    local trimmed

    trimmed="$(tg_trim "$value")"
    if [[ -z "$trimmed" ]]; then
        tg_log_error "Invalid $field: must not be empty."
        return "$TG_EXIT_VALIDATION"
    fi
}

tg_validate_priority() {
    local priority="$1"
    case "$priority" in
        low|medium|high|critical) return 0 ;;
        *)
            tg_log_error "Invalid priority '$priority': expected low, medium, high, or critical."
            return "$TG_EXIT_VALIDATION"
            ;;
    esac
}

tg_validate_task_status() {
    local status="$1"
    case "$status" in
        pending|in_progress|completed|cancelled) return 0 ;;
        *)
            tg_log_error "Invalid task status '$status': expected pending, in_progress, completed, or cancelled."
            return "$TG_EXIT_VALIDATION"
            ;;
    esac
}

tg_validate_percentage() {
    local value="$1"
    local field="${2:-percentage}"

    if [[ ! "$value" =~ ^[0-9]+$ ]] || (( value < 0 || value > 100 )); then
        tg_log_error "Invalid $field '$value': expected an integer between 0 and 100."
        return "$TG_EXIT_VALIDATION"
    fi
}

tg_validate_iso_datetime() {
    local dt="$1"
    local field="${2:-timestamp}"

    if [[ ! "$dt" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}([T\ ][0-9]{2}:[0-9]{2}(:[0-9]{2})?([Zz]|[+-][0-9]{2}:?[0-9]{2})?)?$ ]]; then
        tg_log_error "Invalid $field '$dt': expected ISO-8601 date/time (e.g., 2026-12-01 or 2026-12-01T18:00:00+06:00)."
        return "$TG_EXIT_VALIDATION"
    fi
}
