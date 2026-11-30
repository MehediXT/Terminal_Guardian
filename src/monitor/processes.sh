#!/usr/bin/env bash
# Read-only top process listing via ps (Phase 5).

if [[ -n "${_TG_MONITOR_PROCESSES_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_PROCESSES_LOADED=1

tg_monitor_processes() {
    tg_log_warn "Process monitoring is scheduled for Phase 5 (Linux monitoring)."
    return "$TG_EXIT_OK"
}
