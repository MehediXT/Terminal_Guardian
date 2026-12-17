#!/usr/bin/env bash
# Alert evaluation (system thresholds, task deadlines, reminders, focus) and CLI handler.

if [[ -n "${_TG_ALERTS_CHECKER_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_ALERTS_CHECKER_LOADED=1

tg_alerts_usage() {
    cat <<'EOF'
Usage: tg alerts <subcommand>

Subcommands:
  list                 Show configured alert rules
  config               Show thresholds, config file location, and timer state
  check [--quiet]      Run one evaluation pass: system thresholds, task deadlines,
                       due reminders, and finished focus sessions (used by the systemd timer)
  history [--limit <n>] [--unack]
                       Show recent alert events
  ack <id|all>         Acknowledge an alert (or all unacknowledged alerts)
  test                 Send a test desktop notification
  enable | disable     Turn the background systemd user timer on or off
EOF
}

# Returns 0 when an alert of this type was raised within the cooldown window.
_tg_alert_in_cooldown() {
    local alert_type="$1" minutes="$2"
    local cnt
    cnt="$(tg_db_select \
        "SELECT COUNT(*) FROM alert_events WHERE alert_type = :'atype' AND created_at >= NOW() - (:'mins' || ' minutes')::INTERVAL;" \
        "SELECT COUNT(*) FROM alert_events WHERE alert_type = $(tg_sqlite_quote "$alert_type") AND datetime(created_at) >= datetime('now', '-${minutes} minutes');" \
        -v atype="$alert_type" -v mins="$minutes")" || return 1
    [[ "$(tg_trim "$cnt")" =~ ^[1-9] ]]
}

_tg_alert_record() {
    local alert_type="$1" severity="$2" message="$3" metric="${4:-}" threshold="${5:-}"
    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
        tg_db_sqlite_query "
            INSERT INTO alert_events (alert_type, severity, message, metric_value, threshold_value)
            VALUES ($(tg_sqlite_quote "$alert_type"), $(tg_sqlite_quote "$severity"), $(tg_sqlite_quote "$message"),
                    ${metric:-NULL}, ${threshold:-NULL});
        " >/dev/null
    else
        tg_db_query "
            INSERT INTO alert_events (alert_type, severity, message, metric_value, threshold_value)
            VALUES (:'atype', :'sev', :'msg', NULLIF(:'metric', '')::NUMERIC, NULLIF(:'thr', '')::NUMERIC);
        " -v atype="$alert_type" -v sev="$severity" -v msg="$message" -v metric="$metric" -v thr="$threshold" >/dev/null
    fi
}

_tg_alert_raise() {
    local alert_type="$1" severity="$2" message="$3" metric="${4:-}" threshold="${5:-}" cooldown="${6:-$TG_ALERT_COOLDOWN_MINUTES}"
    if _tg_alert_in_cooldown "$alert_type" "$cooldown"; then
        tg_log_debug "Alert $alert_type suppressed (cooldown ${cooldown}m)."
        _ALERTS_SUPPRESSED=$(( _ALERTS_SUPPRESSED + 1 ))
        return 0
    fi
    _tg_alert_record "$alert_type" "$severity" "$message" "$metric" "$threshold" || return $?
    local urgency="normal"
    [[ "$severity" == "critical" ]] && urgency="critical"
    tg_notify_send "${severity^} alert" "$message" "$urgency" || true
    _ALERTS_RAISED=$(( _ALERTS_RAISED + 1 ))
    printf '[%s] %s\n' "${severity^^}" "$message"
}

_tg_alerts_record_sample() {
    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
        tg_db_sqlite_query "
            INSERT INTO system_samples (cpu_percent, memory_percent, disk_percent, load_1m)
            VALUES (${TG_MON_CPU_PCT}, ${TG_MON_MEM_PCT}, ${TG_MON_DISK_PCT}, ${TG_MON_LOAD1});
            DELETE FROM system_samples WHERE datetime(sampled_at) < datetime('now', '-30 days');
        " >/dev/null
    else
        tg_db_query "
            INSERT INTO system_samples (cpu_percent, memory_percent, disk_percent, load_1m)
            VALUES (:'cpu'::NUMERIC, :'mem'::NUMERIC, :'disk'::NUMERIC, :'load'::NUMERIC);
            DELETE FROM system_samples WHERE sampled_at < NOW() - INTERVAL '30 days';
        " -v cpu="$TG_MON_CPU_PCT" -v mem="$TG_MON_MEM_PCT" -v disk="$TG_MON_DISK_PCT" -v load="$TG_MON_LOAD1" >/dev/null
    fi
}

_tg_alerts_check_deadlines() {
    local hours="$TG_DEADLINE_WARN_HOURS"
    local rows
    rows="$(tg_db_select "
        SELECT id, title,
               CASE WHEN deadline < NOW() THEN 'overdue' ELSE 'soon' END,
               TO_CHAR(deadline, 'YYYY-MM-DD HH24:MI')
        FROM tasks
        WHERE status IN ('pending', 'in_progress')
          AND deadline IS NOT NULL
          AND deadline <= NOW() + (:'hours' || ' hours')::INTERVAL
        ORDER BY deadline ASC
        LIMIT 20;
    " "
        SELECT id, title,
               CASE WHEN datetime(deadline) < datetime('now') THEN 'overdue' ELSE 'soon' END,
               strftime('%Y-%m-%d %H:%M', deadline, 'localtime')
        FROM tasks
        WHERE status IN ('pending', 'in_progress')
          AND deadline IS NOT NULL
          AND datetime(deadline) <= datetime('now', '+${hours} hours')
        ORDER BY datetime(deadline) ASC
        LIMIT 20;
    " -v hours="$hours")" || return $?

    local id title kind due
    while IFS=$'\x1f' read -r id title kind due; do
        [[ -z "$id" ]] && continue
        if [[ "$kind" == "overdue" ]]; then
            # Remind about overdue tasks at most once a day.
            _tg_alert_raise "task_overdue:$id" "warning" "Task #$id is overdue (was due $due): $title" "" "" 1440 || return $?
        else
            _tg_alert_raise "task_due:$id" "info" "Task #$id is due at $due: $title" "" "" $(( hours * 60 )) || return $?
        fi
    done <<< "$rows"
}

tg_alerts_check() {
    local quiet="false"
    case "${1:-}" in
        -q|--quiet) quiet="true" ;;
        "") ;;
        *) tg_log_error "Unknown option for alerts check: $1"; return "$TG_EXIT_USAGE" ;;
    esac

    tg_alerts_validate_config || return $?
    tg_db_resolve_backend || return $?
    _ALERTS_RAISED=0
    _ALERTS_SUPPRESSED=0

    tg_monitor_snapshot 1
    _tg_alerts_record_sample || tg_log_warn "Failed to record system sample."

    local metric value threshold label
    for metric in cpu memory disk; do
        case "$metric" in
            cpu)    value="$TG_MON_CPU_PCT";  threshold="$TG_CPU_THRESHOLD";    label="CPU usage" ;;
            memory) value="$TG_MON_MEM_PCT";  threshold="$TG_MEMORY_THRESHOLD"; label="Memory usage" ;;
            disk)   value="$TG_MON_DISK_PCT"; threshold="$TG_DISK_THRESHOLD";   label="Disk usage (/)" ;;
        esac
        if (( value >= threshold )); then
            _tg_alert_raise "$metric" "$(tg_alerts_severity_for "$value" "$threshold")" \
                "$label is ${value}% (threshold ${threshold}%)" "$value" "$threshold" || return $?
        fi
    done

    _tg_alerts_check_deadlines || tg_log_warn "Deadline check failed."

    tg_reminders_check_due || tg_log_warn "Reminder check failed."

    if declare -F tg_diary_remind_check >/dev/null 2>&1 && tg_diary_remind_check; then
        printf "Diary reminder sent: today's page is still empty.\n"
    fi

    if declare -F tg_break_check >/dev/null 2>&1 && tg_break_check; then
        printf 'Break is over.\n'
    fi
    if tg_focus_autocomplete; then
        printf 'Focus session completed: %s focused.\n' "$(tg_format_duration "$_FS_LAST_ELAPSED")"
    fi

    if [[ "$quiet" != "true" ]]; then
        printf 'Check complete: CPU %s%%, memory %s%%, disk %s%% | %d alert(s) raised, %d suppressed by cooldown, %d reminder(s) delivered.\n' \
            "$TG_MON_CPU_PCT" "$TG_MON_MEM_PCT" "$TG_MON_DISK_PCT" \
            "$_ALERTS_RAISED" "$_ALERTS_SUPPRESSED" "${TG_REMINDERS_SENT:-0}"
    fi
    tg_log_info "alerts check: cpu=${TG_MON_CPU_PCT} mem=${TG_MON_MEM_PCT} disk=${TG_MON_DISK_PCT} raised=${_ALERTS_RAISED}"
}

tg_alerts_history() {
    local limit=20 unack="false"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -n|--limit)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires a number."; return "$TG_EXIT_USAGE"; }
                tg_validate_positive_int "$2" "limit" || return $?
                limit="$2"; shift 2 ;;
            -u|--unack) unack="true"; shift ;;
            *) tg_log_error "Unknown option for alerts history: $1"; return "$TG_EXIT_USAGE" ;;
        esac
    done

    local sq_filter="1=1"
    [[ "$unack" == "true" ]] && sq_filter="acknowledged_at IS NULL"
    local rows
    rows="$(tg_db_select "
        SELECT id, TO_CHAR(created_at, 'YYYY-MM-DD HH24:MI'), severity,
               CASE WHEN acknowledged_at IS NULL THEN '' ELSE 'ack' END, message
        FROM alert_events
        WHERE (:'unack' <> 'true' OR acknowledged_at IS NULL)
        ORDER BY created_at DESC
        LIMIT :'lim'::INTEGER;
    " "
        SELECT id, strftime('%Y-%m-%d %H:%M', created_at, 'localtime'), severity,
               CASE WHEN acknowledged_at IS NULL THEN '' ELSE 'ack' END, message
        FROM alert_events
        WHERE ${sq_filter}
        ORDER BY created_at DESC
        LIMIT ${limit};
    " -v unack="$unack" -v lim="$limit")" || return $?

    if [[ -z "$rows" ]]; then
        printf 'No alert events recorded.\n'
        return 0
    fi
    tg_cli_colors
    printf '%-5s %-16s %-9s %-4s %s\n' "ID" "WHEN" "SEVERITY" "ACK" "MESSAGE"
    local id when sev ack msg col
    while IFS=$'\x1f' read -r id when sev ack msg; do
        [[ -z "$id" ]] && continue
        case "$sev" in
            critical) col="$C_RED" ;;
            warning)  col="$C_YELLOW" ;;
            *)        col="$C_CYAN" ;;
        esac
        printf '%-5s %-16s %s%-9s%s %-4s %s\n' "$id" "$when" "$col" "$sev" "$C_RST" "$ack" "$msg"
    done <<< "$rows"
}

tg_alerts_ack() {
    local target="${1:-}"
    [[ -n "$target" ]] || { tg_log_error "Usage: tg alerts ack <id|all>"; return "$TG_EXIT_USAGE"; }
    if [[ "$target" != "all" ]]; then
        tg_validate_positive_int "$target" "alert ID" || return $?
    fi
    tg_db_resolve_backend || return $?

    local n
    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
        local where="acknowledged_at IS NULL"
        [[ "$target" != "all" ]] && where="id = ${target} AND acknowledged_at IS NULL"
        n="$(tg_db_sqlite_query "
            UPDATE alert_events SET acknowledged_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now') WHERE ${where};
            SELECT changes();
        " -noheader)" || return $?
    else
        n="$(tg_db_query "
            WITH a AS (
                UPDATE alert_events SET acknowledged_at = NOW()
                WHERE acknowledged_at IS NULL AND (:'target' = 'all' OR id = NULLIF(:'target', 'all')::BIGINT)
                RETURNING id
            )
            SELECT COUNT(*) FROM a;
        " -t -A -v target="$target")" || return $?
    fi
    printf 'Acknowledged %s alert(s).\n' "$(tg_trim "$n")"
}

tg_alerts_timer() {
    local action="$1"
    if ! command -v systemctl >/dev/null 2>&1; then
        tg_log_error "systemctl is not available; schedule 'tg alerts check' with cron instead."
        return "$TG_EXIT_DEPENDENCY"
    fi
    local unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    if [[ ! -f "$unit_dir/terminal-guardian.timer" ]]; then
        tg_log_error "Timer unit not installed in $unit_dir. Run 'make install' first."
        return "$TG_EXIT_ERROR"
    fi
    systemctl --user daemon-reload || true
    if [[ "$action" == "enable" ]]; then
        systemctl --user enable --now terminal-guardian.timer || return "$TG_EXIT_ERROR"
        printf 'Background checks enabled (every 5 minutes).\n'
    else
        systemctl --user disable --now terminal-guardian.timer || return "$TG_EXIT_ERROR"
        printf 'Background checks disabled.\n'
    fi
}

tg_alerts_cmd() {
    local subcmd="${1:-list}"
    shift || true

    case "$subcmd" in
        -h|--help|help) tg_alerts_usage ;;
        list|rules)     tg_alerts_list_rules ;;
        config)         tg_alerts_show_config ;;
        check)          tg_alerts_check "$@" ;;
        history|log)    tg_alerts_history "$@" ;;
        ack)            tg_alerts_ack "$@" ;;
        test)
            if [[ "${TG_NOTIFICATION_ENABLED:-true}" != "true" ]]; then
                printf 'Notifications are disabled (TG_NOTIFICATION_ENABLED=%s).\n' "$TG_NOTIFICATION_ENABLED"
                return 0
            fi
            tg_notify_send "Test" "Desktop notifications are working." normal && printf 'Test notification sent.\n'
            ;;
        enable|disable) tg_alerts_timer "$subcmd" ;;
        *)
            tg_log_error "Unknown alerts subcommand: $subcmd"
            tg_alerts_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
