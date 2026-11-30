#!/usr/bin/env bash
# Read-only memory monitoring via /proc/meminfo (Phase 5).

if [[ -n "${_TG_MONITOR_MEMORY_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_MEMORY_LOADED=1

tg_monitor_memory() {
    tg_log_warn "Memory monitoring is scheduled for Phase 5 (Linux monitoring)."
    return "$TG_EXIT_OK"
}
