#!/usr/bin/env bash
# Weekly productivity and system report generator (7 days ending on --date, default today).

if [[ -n "${_TG_REPORTS_WEEKLY_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_REPORTS_WEEKLY_LOADED=1

tg_report_weekly() {
    _REPORT_KIND="weekly"
    local rc=0
    _tg_report_parse_date "$@" || rc=$?
    (( rc == 100 )) && return 0
    (( rc != 0 )) && return "$rc"

    local to_day="$_REPORT_DAY" from_day
    from_day="$(date -d "$to_day -6 days" '+%Y-%m-%d')"

    tg_db_resolve_backend || return $?
    tg_cli_colors

    local per_day
    per_day="$(tg_db_select "
        SELECT 'T', completed_at::date::text, COUNT(*), 0
        FROM tasks
        WHERE status = 'completed' AND completed_at::date BETWEEN :'from_day'::date AND :'to_day'::date
        GROUP BY 2
        UNION ALL
        SELECT 'F', started_at::date::text, COALESCE(SUM(actual_seconds), 0), COUNT(*)
        FROM focus_sessions
        WHERE status <> 'running' AND started_at::date BETWEEN :'from_day'::date AND :'to_day'::date
        GROUP BY 2
        UNION ALL
        SELECT 'A', created_at::date::text, COUNT(*), 0
        FROM alert_events
        WHERE created_at::date BETWEEN :'from_day'::date AND :'to_day'::date
        GROUP BY 2
        UNION ALL
        SELECT 'D', entry_date::text, COALESCE(mood, 0), 0
        FROM diary_entries
        WHERE entry_date BETWEEN :'from_day'::date AND :'to_day'::date;
    " "
        SELECT 'T', date(completed_at, 'localtime'), COUNT(*), 0
        FROM tasks
        WHERE status = 'completed' AND date(completed_at, 'localtime') BETWEEN '${from_day}' AND '${to_day}'
        GROUP BY 2
        UNION ALL
        SELECT 'F', date(started_at, 'localtime'), COALESCE(SUM(actual_seconds), 0), COUNT(*)
        FROM focus_sessions
        WHERE status <> 'running' AND date(started_at, 'localtime') BETWEEN '${from_day}' AND '${to_day}'
        GROUP BY 2
        UNION ALL
        SELECT 'A', date(created_at, 'localtime'), COUNT(*), 0
        FROM alert_events
        WHERE date(created_at, 'localtime') BETWEEN '${from_day}' AND '${to_day}'
        GROUP BY 2
        UNION ALL
        SELECT 'D', entry_date, COALESCE(mood, 0), 0
        FROM diary_entries
        WHERE entry_date BETWEEN '${from_day}' AND '${to_day}';
    " -v from_day="$from_day" -v to_day="$to_day")" || return $?

    local -A done_by=() focus_by=() sessions_by=() alerts_by=() mood_by=() wrote_by=()
    local kind d v1 v2
    while IFS=$'\x1f' read -r kind d v1 v2; do
        [[ -z "$kind" ]] && continue
        case "$kind" in
            T) done_by["$d"]="$v1" ;;
            F) focus_by["$d"]="$v1"; sessions_by["$d"]="$v2" ;;
            A) alerts_by["$d"]="$v1" ;;
            D) wrote_by["$d"]=1; (( v1 > 0 )) && mood_by["$d"]="$v1" ;;
        esac
    done <<< "$per_day"

    printf '%sWeekly report — %s to %s%s  (%s backend)\n' "$C_BOLD" "$from_day" "$to_day" "$C_RST" "$_TG_RESOLVED_BACKEND"
    tg_print_hr
    printf '  %-10s %-4s %6s %9s %9s %7s %5s  %s\n' "DATE" "DAY" "TASKS" "FOCUS" "SESSIONS" "ALERTS" "MOOD" "FOCUS CHART"

    local i day total_done=0 total_secs=0 total_sessions=0 total_alerts=0 max_secs=1 best_day="" best_secs=0
    local mood_sum=0 mood_n=0 wrote_n=0 best_mood_day="" best_mood=0 low_mood_day="" low_mood=11
    for (( i = 6; i >= 0; i-- )); do
        day="$(date -d "$to_day -$i days" '+%Y-%m-%d')"
        (( ${focus_by[$day]:-0} > max_secs )) && max_secs="${focus_by[$day]}"
    done
    for (( i = 6; i >= 0; i-- )); do
        day="$(date -d "$to_day -$i days" '+%Y-%m-%d')"
        local dn="${done_by[$day]:-0}" fs="${focus_by[$day]:-0}" sn="${sessions_by[$day]:-0}" an="${alerts_by[$day]:-0}"
        total_done=$(( total_done + dn )); total_secs=$(( total_secs + fs ))
        total_sessions=$(( total_sessions + sn )); total_alerts=$(( total_alerts + an ))
        if (( fs > best_secs )); then best_secs="$fs"; best_day="$day"; fi
        local md="${mood_by[$day]:-}" mtxt="-" mcol=""
        [[ -n "${wrote_by[$day]:-}" ]] && wrote_n=$(( wrote_n + 1 ))
        if [[ -n "$md" ]]; then
            mood_sum=$(( mood_sum + md )); mood_n=$(( mood_n + 1 ))
            (( md > best_mood )) && { best_mood=$md; best_mood_day="$day"; }
            (( md < low_mood )) && { low_mood=$md; low_mood_day="$day"; }
            mtxt="$md"
            mcol="$C_GREEN"
            (( md <= 6 )) && mcol="$C_YELLOW"
            (( md <= 4 )) && mcol="$C_RED"
        fi
        local bar_len=$(( fs * 24 / max_secs )) bar="" j
        for (( j = 0; j < bar_len; j++ )); do bar+="█"; done
        printf '  %-10s %-4s %6s %9s %9s %7s %s%5s%s  %s%s%s\n' "$day" "$(date -d "$day" '+%a')" "$dn" \
            "$(tg_format_duration "$fs")" "$sn" "$an" "$mcol" "$mtxt" "$C_RST" "$C_GREEN" "$bar" "$C_RST"
    done
    tg_print_hr
    printf '  %-15s %6s %9s %9s %7s\n' "Total" "$total_done" "$(tg_format_duration "$total_secs")" "$total_sessions" "$total_alerts"
    printf '  Daily average  : %s focused, %s task(s) completed\n' \
        "$(tg_format_duration $(( total_secs / 7 )))" "$(awk -v n="$total_done" 'BEGIN { printf "%.1f", n / 7 }')"
    [[ -n "$best_day" ]] && printf '  Most focused   : %s (%s)\n' "$(date -d "$best_day" '+%A %d %b')" "$(tg_format_duration "$best_secs")"
    if (( mood_n > 0 )); then
        local avg10=$(( (mood_sum * 10 + mood_n / 2) / mood_n )) avg_label=""
        declare -F tg_diary_mood_label >/dev/null 2>&1 && tg_diary_mood_label avg_label $(( (avg10 + 5) / 10 ))
        printf '  Average mood   : %d.%d / 10%s over %d rated day(s); diary written %d of 7 days\n' \
            $(( avg10 / 10 )) $(( avg10 % 10 )) "${avg_label:+ (${avg_label})}" "$mood_n" "$wrote_n"
        printf '  Best day       : %s (%d/10)\n' "$(date -d "$best_mood_day" '+%A %d %b')" "$best_mood"
        (( mood_n > 1 && low_mood < best_mood )) && printf '  Hardest day    : %s (%d/10)\n' "$(date -d "$low_mood_day" '+%A %d %b')" "$low_mood"
    else
        printf "  Average mood   : %sno moods this week (tg diary mood N)%s\n" "$C_DIM" "$C_RST"
    fi

    local cats
    cats="$(tg_db_select "
        SELECT COALESCE(c.name, '(uncategorized)'), COUNT(*)
        FROM tasks t LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.status = 'completed' AND t.completed_at::date BETWEEN :'from_day'::date AND :'to_day'::date
        GROUP BY 1 ORDER BY 2 DESC LIMIT 5;
    " "
        SELECT COALESCE(c.name, '(uncategorized)'), COUNT(*)
        FROM tasks t LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.status = 'completed' AND date(t.completed_at, 'localtime') BETWEEN '${from_day}' AND '${to_day}'
        GROUP BY 1 ORDER BY 2 DESC LIMIT 5;
    " -v from_day="$from_day" -v to_day="$to_day")" || return $?
    if [[ -n "$cats" ]]; then
        _tg_report_section "Completed by category"
        local name cnt
        while IFS=$'\x1f' read -r name cnt; do
            [[ -z "$name" ]] && continue
            printf '  %-24s %s\n' "$name" "$cnt"
        done <<< "$cats"
    fi

    local overdue
    overdue="$(tg_db_select \
        "SELECT COUNT(*) FROM tasks WHERE status IN ('pending','in_progress') AND deadline < NOW();" \
        "SELECT COUNT(*) FROM tasks WHERE status IN ('pending','in_progress') AND datetime(deadline) < datetime('now');")" || return $?
    if [[ "$(tg_trim "$overdue")" != "0" ]]; then
        printf "\n  %s%s overdue task(s) need attention — run 'tg task overdue'.%s\n" "$C_YELLOW" "$(tg_trim "$overdue")" "$C_RST"
    fi
}
