#!/usr/bin/env bash
# Read-only network interface counter monitoring via /sys/class/net (Phase 5).

if [[ -n "${_TG_MONITOR_NETWORK_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_MONITOR_NETWORK_LOADED=1

tg_monitor_network() {
    tg_log_warn "Network monitoring is scheduled for Phase 5 (Linux monitoring)."
    return "$TG_EXIT_OK"
}
