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

readonly _TG_ISO_DT_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}([T ][0-9]{2}:[0-9]{2}(:[0-9]{2})?([Zz]|[+-][0-9]{2}:?[0-9]{2})?)?$'
readonly _TG_REL_DT_RE='^(today|tomorrow|yesterday)( [0-9]{1,2}:[0-9]{2})?$'
readonly _TG_OFFSET_DT_RE='^\+([1-9][0-9]*)([mhdw])$'

tg_validate_iso_datetime() {
    local dt="$1"
    local field="${2:-timestamp}"

    if [[ "$dt" =~ $_TG_ISO_DT_RE || "${dt,,}" =~ $_TG_REL_DT_RE || "${dt,,}" =~ $_TG_OFFSET_DT_RE ]]; then
        return 0
    fi
    tg_log_error "Invalid $field '$dt': expected ISO-8601 date/time (e.g., 2026-12-01, 2026-12-01T18:00:00+06:00), 'today 17:00', 'tomorrow', or '+2h'/'+3d'."
    return "$TG_EXIT_VALIDATION"
}

# Normalize a validated date/time into an absolute ISO-8601 timestamp with the
# local UTC offset (e.g. 2026-12-01T23:59:59+06:00) so both PostgreSQL and
# SQLite compare it correctly. A date without a time means "end of that day",
# so a task due today is not reported overdue until the day is over.
tg_normalize_datetime() {
    local dt="$1"
    local field="${2:-timestamp}"
    local spec

    tg_validate_iso_datetime "$dt" "$field" || return $?

    local lower="${dt,,}"
    if [[ "$lower" =~ $_TG_OFFSET_DT_RE ]]; then
        local n="${BASH_REMATCH[1]}" unit
        case "${BASH_REMATCH[2]}" in
            m) unit="minutes" ;;
            h) unit="hours" ;;
            d) unit="days" ;;
            w) unit="weeks" ;;
        esac
        spec="now + $n $unit"
    elif [[ "$lower" =~ $_TG_REL_DT_RE ]]; then
        if [[ -n "${BASH_REMATCH[2]}" ]]; then
            spec="$lower"
        else
            spec="$lower 23:59:59"
        fi
    elif [[ "$dt" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
        spec="$dt 23:59:59"
    else
        spec="$dt"
    fi

    local out
    if ! out="$(date -d "$spec" '+%Y-%m-%dT%H:%M:%S%:z' 2>/dev/null)"; then
        tg_log_error "Invalid $field '$dt': not a real calendar date/time."
        return "$TG_EXIT_VALIDATION"
    fi
    printf '%s' "$out"
}
