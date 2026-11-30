#!/usr/bin/env bash
# Task reminder scheduling and due-check helpers (Phase 3/6).

if [[ -n "${_TG_PRODUCTIVITY_REMINDERS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_REMINDERS_LOADED=1

tg_reminders_check_due() {
    tg_log_warn "Reminder due-check is scheduled for Phase 6 (Alerts and notifications)."
    return "$TG_EXIT_OK"
}
