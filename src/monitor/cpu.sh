#!/usr/bin/env bash
# Read-only CPU and load average monitoring via /proc/stat and /proc/loadavg (Phase 5).

if [[ -n "${_TG_MONITOR_CPU_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_CPU_LOADED=1

tg_monitor_cpu() {
    tg_log_warn "CPU monitoring is scheduled for Phase 5 (Linux monitoring)."
    return "$TG_EXIT_OK"
}
