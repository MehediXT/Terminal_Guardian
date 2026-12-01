#!/usr/bin/env bash
# Alert threshold rules and cooldown configuration.

if [[ -n "${_TG_ALERTS_RULES_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_ALERTS_RULES_LOADED=1

# Validate the numeric settings that alert evaluation depends on.
tg_alerts_validate_config() {
    local key
    for key in TG_CPU_THRESHOLD TG_MEMORY_THRESHOLD TG_DISK_THRESHOLD; do
        tg_validate_percentage "${!key}" "$key" || return $?
    done
    tg_validate_positive_int "$TG_ALERT_COOLDOWN_MINUTES" "TG_ALERT_COOLDOWN_MINUTES" || return $?
    tg_validate_positive_int "$TG_DEADLINE_WARN_HOURS" "TG_DEADLINE_WARN_HOURS" || return $?
}

# Severity for a metric value: critical when 5+ points over (or >= 95%), else warning.
tg_alerts_severity_for() {
    local value="$1" threshold="$2"
    if (( value >= 95 || value >= threshold + 5 )); then
        printf 'critical'
    else
        printf 'warning'
    fi
}

tg_alerts_list_rules() {
    printf 'CPU threshold:    %s%%\n' "$TG_CPU_THRESHOLD"
    printf 'Memory threshold: %s%%\n' "$TG_MEMORY_THRESHOLD"
    printf 'Disk threshold:   %s%%\n' "$TG_DISK_THRESHOLD"
    printf 'Cooldown:         %s minutes\n' "$TG_ALERT_COOLDOWN_MINUTES"
    printf 'Deadline warning: %s hours before due\n' "$TG_DEADLINE_WARN_HOURS"
    printf 'Notifications:    %s\n' "$TG_NOTIFICATION_ENABLED"
}

tg_alerts_show_config() {
    tg_alerts_list_rules
    printf '\nConfig file:      %s%s\n' "$TG_CONFIG_FILE" "$([[ -f "$TG_CONFIG_FILE" ]] || printf ' (not created; using defaults)')"
    printf 'Edit these keys there: TG_CPU_THRESHOLD, TG_MEMORY_THRESHOLD, TG_DISK_THRESHOLD,\n'
    printf '                       TG_ALERT_COOLDOWN_MINUTES, TG_DEADLINE_WARN_HOURS, TG_NOTIFICATION_ENABLED\n'
    if command -v systemctl >/dev/null 2>&1; then
        local timer_state
        timer_state="$(systemctl --user is-active terminal-guardian.timer 2>/dev/null || true)"
        printf 'Background timer: %s\n' "${timer_state:-unknown}"
    fi
}
