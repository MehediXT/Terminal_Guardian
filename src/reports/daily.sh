#!/usr/bin/env bash
# Daily productivity and system report generator.

if [[ -n "${_TG_REPORTS_DAILY_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_REPORTS_DAILY_LOADED=1

# Parse --date YYYY-MM-DD (default today) into _REPORT_DAY.
_tg_report_parse_date() {
    _REPORT_DAY="$(date '+%Y-%m-%d')"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -d|--date)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires a date (YYYY-MM-DD)."; return "$TG_EXIT_USAGE"; }
                if [[ "$2" == "today" || "$2" == "yesterday" ]]; then
                    _REPORT_DAY="$(date -d "$2" '+%Y-%m-%d')"
                elif [[ "$2" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && date -d "$2" >/dev/null 2>&1; then
                    _REPORT_DAY="$2"
                else
                    tg_log_error "Invalid date '$2': expected YYYY-MM-DD, today, or yesterday."
                    return "$TG_EXIT_VALIDATION"
                fi
                shift 2
                ;;
            -h|--help)
                printf 'Usage: tg report %s [--date YYYY-MM-DD|today|yesterday]\n' "${_REPORT_KIND:-daily}"
                return 100
                ;;
            *)
                tg_log_error "Unknown option for report: $1"
                return "$TG_EXIT_USAGE"
                ;;
        esac
    done
}

_tg_report_section() {
    printf '\n%s%s%s\n' "$C_BOLD" "$1" "$C_RST"
}

tg_report_daily() {
    _REPORT_KIND="daily"
    local rc=0
    _tg_report_parse_date "$@" || rc=$?
    (( rc == 100 )) && return 0
    (( rc != 0 )) && return "$rc"
    local day="$_REPORT_DAY"

    tg_db_resolve_backend || return $?
    tg_cli_colors

    local summary
    summary="$(tg_db_select "
        SELECT
            (SELECT COUNT(*) FROM tasks WHERE status = 'completed' AND completed_at::date = :'day'::date),
            (SELECT COUNT(*) FROM tasks WHERE created_at::date = :'day'::date),
            (SELECT COUNT(*) FROM tasks WHERE status IN ('pending','in_progress') AND deadline::date = :'day'::date),
            (SELECT COUNT(*) FROM tasks WHERE status IN ('pending','in_progress') AND deadline < NOW()),
            (SELECT COUNT(*) FROM tasks WHERE status IN ('pending','in_progress')),
            (SELECT COUNT(*) FROM focus_sessions WHERE started_at::date = :'day'::date AND status <> 'running'),
            (SELECT COUNT(*) FROM focus_sessions WHERE started_at::date = :'day'::date AND status = 'completed'),
            (SELECT COALESCE(SUM(actual_seconds), 0) FROM focus_sessions WHERE started_at::date = :'day'::date),
            (SELECT COUNT(*) FROM alert_events WHERE created_at::date = :'day'::date),
            (SELECT COUNT(*) FROM alert_events WHERE created_at::date = :'day'::date AND severity = 'critical'),
            (SELECT COALESCE(ROUND(AVG(cpu_percent)), -1) FROM system_samples WHERE sampled_at::date = :'day'::date),
            (SELECT COALESCE(ROUND(MAX(cpu_percent)), -1) FROM system_samples WHERE sampled_at::date = :'day'::date),
            (SELECT COALESCE(ROUND(AVG(memory_percent)), -1) FROM system_samples WHERE sampled_at::date = :'day'::date),
            (SELECT COALESCE(ROUND(MAX(memory_percent)), -1) FROM system_samples WHERE sampled_at::date = :'day'::date);
    " "
        SELECT
            (SELECT COUNT(*) FROM tasks WHERE status = 'completed' AND date(completed_at, 'localtime') = '${day}'),
            (SELECT COUNT(*) FROM tasks WHERE date(created_at, 'localtime') = '${day}'),
            (SELECT COUNT(*) FROM tasks WHERE status IN ('pending','in_progress') AND date(deadline, 'localtime') = '${day}'),
            (SELECT COUNT(*) FROM tasks WHERE status IN ('pending','in_progress') AND datetime(deadline) < datetime('now')),
            (SELECT COUNT(*) FROM tasks WHERE status IN ('pending','in_progress')),
            (SELECT COUNT(*) FROM focus_sessions WHERE date(started_at, 'localtime') = '${day}' AND status <> 'running'),
            (SELECT COUNT(*) FROM focus_sessions WHERE date(started_at, 'localtime') = '${day}' AND status = 'completed'),
            (SELECT COALESCE(SUM(actual_seconds), 0) FROM focus_sessions WHERE date(started_at, 'localtime') = '${day}'),
            (SELECT COUNT(*) FROM alert_events WHERE date(created_at, 'localtime') = '${day}'),
            (SELECT COUNT(*) FROM alert_events WHERE date(created_at, 'localtime') = '${day}' AND severity = 'critical'),
            (SELECT COALESCE(CAST(ROUND(AVG(cpu_percent)) AS INTEGER), -1) FROM system_samples WHERE date(sampled_at, 'localtime') = '${day}'),
            (SELECT COALESCE(CAST(ROUND(MAX(cpu_percent)) AS INTEGER), -1) FROM system_samples WHERE date(sampled_at, 'localtime') = '${day}'),
            (SELECT COALESCE(CAST(ROUND(AVG(memory_percent)) AS INTEGER), -1) FROM system_samples WHERE date(sampled_at, 'localtime') = '${day}'),
            (SELECT COALESCE(CAST(ROUND(MAX(memory_percent)) AS INTEGER), -1) FROM system_samples WHERE date(sampled_at, 'localtime') = '${day}');
    " -v day="$day")" || return $?

    local done_n created_n due_n overdue_n active_n f_sessions f_completed f_secs al_n al_crit cpu_avg cpu_max mem_avg mem_max
    IFS=$'\x1f' read -r done_n created_n due_n overdue_n active_n f_sessions f_completed f_secs al_n al_crit cpu_avg cpu_max mem_avg mem_max <<< "$summary"

    printf '%sDaily report — %s%s  (%s backend)\n' "$C_BOLD" "$(date -d "$day" '+%A, %d %B %Y')" "$C_RST" "$_TG_RESOLVED_BACKEND"
    tg_print_hr

    _tg_report_section "Tasks"
    printf '  Completed        : %s\n' "${done_n:-0}"
    printf '  Created          : %s\n' "${created_n:-0}"
    printf '  Still due today  : %s\n' "${due_n:-0}"
    printf '  Overdue (now)    : %s%s%s\n' "$([[ "${overdue_n:-0}" != "0" ]] && printf '%s' "$C_RED")" "${overdue_n:-0}" "$C_RST"
    printf '  Active backlog   : %s\n' "${active_n:-0}"

    local completed_list
    completed_list="$(tg_db_select "
        SELECT TO_CHAR(t.completed_at, 'HH24:MI'), t.title, COALESCE(c.name, '-')
        FROM tasks t LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.status = 'completed' AND t.completed_at::date = :'day'::date
        ORDER BY t.completed_at LIMIT 15;
    " "
        SELECT strftime('%H:%M', t.completed_at, 'localtime'), t.title, COALESCE(c.name, '-')
        FROM tasks t LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.status = 'completed' AND date(t.completed_at, 'localtime') = '${day}'
        ORDER BY t.completed_at LIMIT 15;
    " -v day="$day")" || return $?
    if [[ -n "$completed_list" ]]; then
        printf '  %sDone:%s\n' "$C_DIM" "$C_RST"
        local tm title cat
        while IFS=$'\x1f' read -r tm title cat; do
            [[ -z "$tm" ]] && continue
            printf '    %s✓%s %s  %s %s(%s)%s\n' "$C_GREEN" "$C_RST" "$tm" "$title" "$C_DIM" "$cat" "$C_RST"
        done <<< "$completed_list"
    fi

    _tg_report_section "Focus"
    printf '  Sessions         : %s (%s completed)\n' "${f_sessions:-0}" "${f_completed:-0}"
    printf '  Time focused     : %s\n' "$(tg_format_duration "${f_secs:-0}")"
    if (( ${f_secs:-0} > 0 )); then
        local goal_min=$(( ${TG_FOCUS_MINUTES:-50} * 4 ))
        local pct=$(( ${f_secs} * 100 / (goal_min * 60) ))
        printf '  Daily goal       : %s %d%% of %s\n' "$(tg_bar "$pct" 20)" "$(( pct > 100 ? 100 : pct ))" "$(tg_format_duration $(( goal_min * 60 )))"
    fi

    _tg_report_section "System"
    printf '  Alerts           : %s (%s critical)\n' "${al_n:-0}" "${al_crit:-0}"
    if [[ "${cpu_avg:--1}" != "-1" ]]; then
        printf '  CPU avg / peak   : %s%% / %s%%\n' "$cpu_avg" "$cpu_max"
        printf '  Memory avg / peak: %s%% / %s%%\n' "$mem_avg" "$mem_max"
    else
        printf "  %sNo system samples for this day (enable them with 'tg alerts enable').%s\n" "$C_DIM" "$C_RST"
    fi
}
