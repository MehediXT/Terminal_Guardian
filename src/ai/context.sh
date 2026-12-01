#!/usr/bin/env bash
# Builds compact, read-only application context (tasks, focus, system) for local AI prompts.

if [[ -n "${_TG_AI_CONTEXT_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_AI_CONTEXT_LOADED=1

tg_ai_context_tasks() {
    local rows
    rows="$(tg_db_select "
        SELECT t.id, t.title, t.priority, t.status, COALESCE(TO_CHAR(t.deadline, 'YYYY-MM-DD HH24:MI'), 'none'),
               COALESCE(t.estimated_minutes::TEXT, '?'), COALESCE(c.name, '-')
        FROM tasks t LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.status IN ('pending', 'in_progress')
        ORDER BY CASE t.priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END,
                 t.deadline ASC NULLS LAST, t.id
        LIMIT 25;
    " "
        SELECT t.id, t.title, t.priority, t.status, COALESCE(strftime('%Y-%m-%d %H:%M', t.deadline, 'localtime'), 'none'),
               COALESCE(CAST(t.estimated_minutes AS TEXT), '?'), COALESCE(c.name, '-')
        FROM tasks t LEFT JOIN categories c ON c.id = t.category_id
        WHERE t.status IN ('pending', 'in_progress')
        ORDER BY CASE t.priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END,
                 CASE WHEN t.deadline IS NULL THEN 1 ELSE 0 END, datetime(t.deadline), t.id
        LIMIT 25;
    ")" || return $?

    printf 'Active tasks (id | title | priority | status | deadline | estimate min | category):\n'
    if [[ -z "$rows" ]]; then
        printf '  (none)\n'
        return 0
    fi
    local id title prio status dl est cat
    while IFS=$'\x1f' read -r id title prio status dl est cat; do
        [[ -z "$id" ]] && continue
        printf '  #%s | %s | %s | %s | %s | %s | %s\n' "$id" "$title" "$prio" "$status" "$dl" "$est" "$cat"
    done <<< "$rows"
}

tg_ai_context_recent() {
    local days="${1:-1}"
    local rows
    rows="$(tg_db_select "
        SELECT 'done', TO_CHAR(completed_at, 'YYYY-MM-DD'), title FROM tasks
        WHERE status = 'completed' AND completed_at >= CURRENT_DATE - (:'days'::INTEGER - 1)
        UNION ALL
        SELECT 'focus', TO_CHAR(started_at, 'YYYY-MM-DD'), planned_minutes || ' min planned, '
               || COALESCE(actual_seconds, 0) / 60 || ' min actual, ' || status
        FROM focus_sessions WHERE started_at >= CURRENT_DATE - (:'days'::INTEGER - 1);
    " "
        SELECT 'done', date(completed_at, 'localtime'), title FROM tasks
        WHERE status = 'completed' AND date(completed_at, 'localtime') >= date('now', 'localtime', '-$(( days - 1 )) days')
        UNION ALL
        SELECT 'focus', date(started_at, 'localtime'), planned_minutes || ' min planned, '
               || (COALESCE(actual_seconds, 0) / 60) || ' min actual, ' || status
        FROM focus_sessions WHERE date(started_at, 'localtime') >= date('now', 'localtime', '-$(( days - 1 )) days');
    " -v days="$days")" || return $?

    printf 'Activity in the last %s day(s):\n' "$days"
    if [[ -z "$rows" ]]; then
        printf '  (none)\n'
        return 0
    fi
    local kind d text
    while IFS=$'\x1f' read -r kind d text; do
        [[ -z "$kind" ]] && continue
        if [[ "$kind" == "done" ]]; then
            printf '  %s completed task: %s\n' "$d" "$text"
        else
            printf '  %s focus session: %s\n' "$d" "$text"
        fi
    done <<< "$rows"
}

tg_ai_context_system() {
    tg_monitor_snapshot 0.5
    printf 'System: CPU %s%% (%s cores, load %s %s %s), memory %s%% of %s, swap %s%%, disk / %s%% of %s, uptime %s.\n' \
        "$TG_MON_CPU_PCT" "$TG_MON_CPU_CORES" "$TG_MON_LOAD1" "$TG_MON_LOAD5" "$TG_MON_LOAD15" \
        "$TG_MON_MEM_PCT" "$(tg_monitor_kb_human "$TG_MON_MEM_TOTAL_KB")" "$TG_MON_SWAP_PCT" \
        "$TG_MON_DISK_PCT" "$(tg_monitor_kb_human "$TG_MON_DISK_SIZE_KB")" "$(_tg_monitor_uptime_human)"
    printf 'Top processes by CPU:\n'
    ps -eo comm,%cpu,%mem --sort=-%cpu 2>/dev/null | head -n 6 | tail -n 5 | awk '{ printf "  %s cpu=%s%% mem=%s%%\n", $1, $2, $3 }'
}

# Full context block: tasks + today's activity (+ system when $1 == with-system).
tg_ai_build_context() {
    printf 'Current local time: %s\n\n' "$(date '+%A %Y-%m-%d %H:%M %Z')"
    tg_ai_context_tasks || return $?
    printf '\n'
    tg_ai_context_recent 1 || return $?
    if [[ "${1:-}" == "with-system" ]]; then
        printf '\n'
        tg_ai_context_system
    fi
}
