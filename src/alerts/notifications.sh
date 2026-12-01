#!/usr/bin/env bash
# Desktop notification wrapper via notify-send.

if [[ -n "${_TG_ALERTS_NOTIFICATIONS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_ALERTS_NOTIFICATIONS_LOADED=1

tg_notify_send() {
    local title="$1"
    local body="$2"
    local urgency="${3:-normal}"

    if [[ "${TG_NOTIFICATION_ENABLED:-true}" != "true" ]]; then
        tg_log_debug "Notifications disabled; skipping: $title"
        return 0
    fi

    if ! command -v notify-send >/dev/null 2>&1; then
        tg_log_warn "notify-send not available; cannot send desktop notification."
        return 0
    fi

    case "$urgency" in
        low|normal|critical) ;;
        *) urgency="normal" ;;
    esac

    if ! notify-send -a "Terminal Guardian" -u "$urgency" "Terminal Guardian: $title" "$body" 2>/dev/null; then
        tg_log_warn "notify-send failed (no graphical session?): $title"
        return 1
    fi
}
