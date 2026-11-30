#!/usr/bin/env bash
# Alert threshold rules and cooldown configuration (Phase 6).

if [[ -n "${_TG_ALERTS_RULES_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_ALERTS_RULES_LOADED=1

tg_alerts_list_rules() {
    printf 'CPU threshold:    %s%%\n' "$TG_CPU_THRESHOLD"
    printf 'Memory threshold: %s%%\n' "$TG_MEMORY_THRESHOLD"
    printf 'Disk threshold:   %s%%\n' "$TG_DISK_THRESHOLD"
    printf 'Cooldown:         %s minutes\n' "$TG_ALERT_COOLDOWN_MINUTES"
}
