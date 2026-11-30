#!/usr/bin/env bash
# Read-only disk capacity and usage monitoring via df (Phase 5).

if [[ -n "${_TG_MONITOR_DISK_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_DISK_LOADED=1

tg_monitor_disk() {
    tg_log_warn "Disk monitoring is scheduled for Phase 5 (Linux monitoring)."
    return "$TG_EXIT_OK"
}
