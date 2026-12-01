#!/usr/bin/env bash
# Full-screen interactive TUI dashboard and workspace for Terminal Guardian.

if [[ -n "${_TG_UI_DASHBOARD_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_UI_DASHBOARD_LOADED=1

# ---------------------------------------------------------------------------
# Color, layout, and string utilities
# ---------------------------------------------------------------------------

# 256-color index (0-255) from $1, or the default $2 when unset/invalid.
_tg_ui_color_index() {
    local value="${1:-}"
    if [[ "$value" =~ ^[0-9]{1,3}$ ]] && (( value <= 255 )); then
        printf '%s' "$value"
    else
        printf '%s' "$2"
    fi
}

_tg_ui_init_colors() {
    if [[ "${TG_UI_COLOR:-auto}" == "always" ]] || [[ "${TG_UI_COLOR:-auto}" != "never" && -t 1 && -z "${NO_COLOR:-}" ]]; then
        _UI_RST=$'\033[0m'
        _UI_BOLD=$'\033[1m'
        # Secondary text uses an explicit light grey instead of SGR 2 (faint):
        # faint text and bright-black (90) vanish on dark or transparent
        # terminal backgrounds. Override with TG_UI_MUTED_COLOR /
        # TG_UI_BORDER_COLOR (256-color index).
        _UI_DIM=$'\033[38;5;'"$(_tg_ui_color_index "${TG_UI_MUTED_COLOR:-}" 250)"'m'
        _UI_STRIKE=$'\033[9m'
        _UI_GREEN=$'\033[1;32m'
        _UI_GREEN_SOFT=$'\033[0;32m'
        _UI_CYAN=$'\033[1;36m'
        _UI_YELLOW=$'\033[1;33m'
        _UI_RED=$'\033[1;31m'
        _UI_BLUE=$'\033[1;34m'
        _UI_WHITE=$'\033[1;37m'
        _UI_BORDER=$'\033[0;38;5;'"$(_tg_ui_color_index "${TG_UI_BORDER_COLOR:-}" 246)"'m'
        _UI_ACTIVE_BG=$'\033[42;30;1m'
        _UI_SEL_BG=$'\033[48;5;236m'
    else
        _UI_RST=""
        _UI_BOLD=""
        _UI_DIM=""
        _UI_STRIKE=""
        _UI_GREEN=""
        _UI_GREEN_SOFT=""
        _UI_CYAN=""
        _UI_YELLOW=""
        _UI_RED=""
        _UI_BLUE=""
        _UI_WHITE=""
        _UI_BORDER=""
        _UI_ACTIVE_BG=""
        _UI_SEL_BG=""
    fi
}

_tg_ui_strip_ansi() {
    local s="$1"
    while [[ "$s" =~ $'\033'\[[0-9\;]*m ]]; do
        s="${s//"${BASH_REMATCH[0]}"/}"
    done
    printf '%s' "$s"
}

_tg_ui_truncate() {
    local text="$1"
    local max_len="$2"
    if (( max_len <= 0 )); then
        printf ''
    elif (( ${#text} <= max_len )); then
        printf '%s' "$text"
    elif (( max_len == 1 )); then
        printf '…'
    else
        printf '%s…' "${text:0:$((max_len - 1))}"
    fi
}

_tg_ui_pad_visible() {
    local text="$1"
    local width="$2"
    local plain pad_len

    plain="$(_tg_ui_strip_ansi "$text")"
    pad_len=$(( width - ${#plain} ))
    (( pad_len < 0 )) && pad_len=0
    printf '%s%*s' "$text" "$pad_len" ""
}

_tg_ui_repeat_char() {
    local ch="$1"
    local count="$2"
    (( count <= 0 )) && return 0
    local out=""
    local i
    for (( i = 0; i < count; i++ )); do
        out+="$ch"
    done
    printf '%s' "$out"
}

_tg_ui_bar() {
    local pct="$1"
    local bar_width="${2:-12}"
    local clamped="$pct"
    (( clamped < 0 )) && clamped=0
    (( clamped > 100 )) && clamped=100

    local filled=$(( (clamped * bar_width + 50) / 100 ))
    (( filled > bar_width )) && filled="$bar_width"
    local empty=$(( bar_width - filled ))

    local bar_color="$_UI_GREEN"
    if (( clamped >= 85 )); then
        bar_color="$_UI_RED"
    elif (( clamped >= 60 )); then
        bar_color="$_UI_YELLOW"
    fi

    local fill_str empty_str
    fill_str="$(_tg_ui_repeat_char "█" "$filled")"
    empty_str="$(_tg_ui_repeat_char "░" "$empty")"
    printf '%s%s%s%s%s' "$bar_color" "$fill_str" "$_UI_BORDER" "$empty_str" "$_UI_RST"
}

_tg_ui_format_rate_bps() {
    local bps="$1"
    if (( bps >= 1048576 )); then
        awk -v b="$bps" 'BEGIN { printf "%.1f MB/s", b / 1048576 }'
    elif (( bps >= 1024 )); then
        awk -v b="$bps" 'BEGIN { printf "%.1f KB/s", b / 1024 }'
    else
        printf '%s B/s' "$bps"
    fi
}

_tg_ui_get_terminal_size() {
    local -n out_rows=$1
    local -n out_cols=$2

    out_rows=28
    out_cols=112

    if [[ "${TG_UI_ROWS:-}" =~ ^[0-9]+$ && "${TG_UI_COLS:-}" =~ ^[0-9]+$ ]]; then
        out_rows="$TG_UI_ROWS"
        out_cols="$TG_UI_COLS"
    elif [[ -t 1 ]]; then
        local stty_out s_rows s_cols
        if stty_out="$(stty size 2>/dev/null)" && [[ "$stty_out" =~ ^([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
            s_rows="${BASH_REMATCH[1]}"
            s_cols="${BASH_REMATCH[2]}"
            (( s_rows > 0 )) && out_rows="$s_rows"
            (( s_cols > 0 )) && out_cols="$s_cols"
        elif command -v tput >/dev/null 2>&1; then
            local t_rows t_cols
            t_rows="$(tput lines 2>/dev/null || printf '28')"
            t_cols="$(tput cols 2>/dev/null || printf '112')"
            [[ "$t_rows" =~ ^[0-9]+$ ]] && out_rows="$t_rows"
            [[ "$t_cols" =~ ^[0-9]+$ ]] && out_cols="$t_cols"
        fi
    else
        [[ "${TG_UI_COLS:-}" =~ ^[0-9]+$ ]] && out_cols="$TG_UI_COLS"
        [[ "${TG_UI_ROWS:-}" =~ ^[0-9]+$ ]] && out_rows="$TG_UI_ROWS"
    fi

    (( out_cols < 80 )) && out_cols=80
    (( out_rows < 22 )) && out_rows=22
    return 0
}

# ---------------------------------------------------------------------------
# Live Linux system metrics (non-blocking deltas)
# ---------------------------------------------------------------------------

_PREV_CPU_TOTAL=0
_PREV_CPU_IDLE=0
_PREV_NET_RX=0
_PREV_NET_TX=0
_PREV_NET_TS=0

_tg_ui_collect_system_metrics() {
    _SYS_CPU_PCT="0"
    _SYS_MEM_PCT="0"
    _SYS_MEM_LABEL="0G / 0G"
    _SYS_DISK_PCT="0"
    _SYS_LOAD="0.00, 0.00, 0.00"
    _SYS_UPTIME="0m"
    _SYS_NET_LABEL="↑ 0 B/s  ↓ 0 B/s"

    local now_epoch
    printf -v now_epoch '%(%s)T' -1

    # CPU usage from /proc/stat using delta since previous sample
    if [[ -r /proc/stat ]]; then
        local _c u n s i w q sq st
        read -r _c u n s i w q sq st _ < /proc/stat
        local idle=$(( i + w ))
        local total=$(( u + n + s + idle + q + sq + st ))

        if (( _PREV_CPU_TOTAL == 0 )); then
            if [[ -t 1 ]]; then
                sleep 0.05
                read -r _c u n s i w q sq st _ < /proc/stat
                local idle2=$(( i + w ))
                local total2=$(( u + n + s + idle2 + q + sq + st ))
                local dtotal=$(( total2 - total ))
                local didle=$(( idle2 - idle ))
                (( dtotal > 0 )) && _SYS_CPU_PCT=$(( (100 * (dtotal - didle)) / dtotal ))
                _PREV_CPU_TOTAL="$total2"
                _PREV_CPU_IDLE="$idle2"
            else
                (( total > 0 )) && _SYS_CPU_PCT=$(( (100 * (total - idle)) / total ))
                _PREV_CPU_TOTAL="$total"
                _PREV_CPU_IDLE="$idle"
            fi
        else
            local dtotal=$(( total - _PREV_CPU_TOTAL ))
            local didle=$(( idle - _PREV_CPU_IDLE ))
            if (( dtotal > 0 )); then
                _SYS_CPU_PCT=$(( (100 * (dtotal - didle)) / dtotal ))
                _PREV_CPU_TOTAL="$total"
                _PREV_CPU_IDLE="$idle"
            fi
        fi
    fi

    # Memory usage from /proc/meminfo
    if [[ -r /proc/meminfo ]]; then
        local mem_total_kb=0 mem_avail_kb=0 key val _unit
        while read -r key val _unit; do
            case "$key" in
                MemTotal:)     mem_total_kb="$val" ;;
                MemAvailable:) mem_avail_kb="$val" ;;
            esac
        done < /proc/meminfo
        if (( mem_total_kb > 0 )); then
            local mem_used_kb=$(( mem_total_kb - mem_avail_kb ))
            _SYS_MEM_PCT=$(( (100 * mem_used_kb) / mem_total_kb ))
            _SYS_MEM_LABEL="$(awk -v u="$mem_used_kb" -v t="$mem_total_kb" \
                'BEGIN { printf "%.1fG / %.1fG", u / 1048576, t / 1048576 }')"
        fi
    fi

    # Disk usage for /
    if command -v df >/dev/null 2>&1; then
        local pct_raw
        pct_raw="$(df -P / 2>/dev/null | awk 'NR==2 { gsub(/%/, "", $5); print $5 }')"
        [[ "$pct_raw" =~ ^[0-9]+$ ]] && _SYS_DISK_PCT="$pct_raw"
    fi

    # Load average
    if [[ -r /proc/loadavg ]]; then
        local l1 l2 l3
        read -r l1 l2 l3 _ < /proc/loadavg
        _SYS_LOAD="${l1}, ${l2}, ${l3}"
    fi

    # Uptime
    if [[ -r /proc/uptime ]]; then
        local up_raw up_sec days hours mins
        read -r up_raw _ < /proc/uptime
        up_sec="${up_raw%%.*}"
        days=$(( up_sec / 86400 ))
        hours=$(( (up_sec % 86400) / 3600 ))
        mins=$(( (up_sec % 3600) / 60 ))
        if (( days > 0 )); then
            _SYS_UPTIME="${days}d ${hours}h ${mins}m"
        else
            _SYS_UPTIME="${hours}h ${mins}m"
        fi
    fi

    # Live network rate (bytes/sec since last sample)
    if [[ -r /proc/net/dev ]]; then
        local rx_sum=0 tx_sum=0 line iface rest rx_b tx_b
        while IFS= read -r line; do
            [[ "$line" == *:* ]] || continue
            iface="${line%%:*}"
            iface="${iface//[[:space:]]/}"
            [[ "$iface" == "lo" ]] && continue
            rest="${line#*:}"
            read -r rx_b _ _ _ _ _ _ _ tx_b _ <<< "$rest"
            [[ "$rx_b" =~ ^[0-9]+$ ]] && rx_sum=$(( rx_sum + rx_b ))
            [[ "$tx_b" =~ ^[0-9]+$ ]] && tx_sum=$(( tx_sum + tx_b ))
        done < /proc/net/dev

        if (( _PREV_NET_TS > 0 && now_epoch > _PREV_NET_TS )); then
            local dt=$(( now_epoch - _PREV_NET_TS ))
            local rx_rate=$(( (rx_sum - _PREV_NET_RX) / dt ))
            local tx_rate=$(( (tx_sum - _PREV_NET_TX) / dt ))
            (( rx_rate < 0 )) && rx_rate=0
            (( tx_rate < 0 )) && tx_rate=0
            _SYS_NET_LABEL="↑ $(_tg_ui_format_rate_bps "$tx_rate")  ↓ $(_tg_ui_format_rate_bps "$rx_rate")"
        fi
        _PREV_NET_RX="$rx_sum"
        _PREV_NET_TX="$tx_sum"
        _PREV_NET_TS="$now_epoch"
    fi
}

# ---------------------------------------------------------------------------
# PostgreSQL data & task/focus mutations
# ---------------------------------------------------------------------------

_tg_ui_quiet_psql() {
    command -v psql >/dev/null 2>&1 || return 1
    _tg_db_refresh_env
    PGCONNECT_TIMEOUT=2 _tg_db_pg_exec -v ON_ERROR_STOP=1 -X -q "$@" 2>/dev/null
}

_tg_ui_quiet_sqlite() {
    command -v sqlite3 >/dev/null 2>&1 || return 1
    tg_sqlite_init >/dev/null 2>&1 || return 1
    local db_path
    db_path="$(tg_sqlite_path)"
    local sql="$1"
    shift
    _tg_sqlite_exec "$db_path" "$@" <<< $'PRAGMA foreign_keys = ON;\n'"$sql" 2>/dev/null
}

# Small TTL cache so slow lookups (Ollama, reports, ps) are not re-run on every
# 1-second frame. Result is left in _UI_CACHE_OUT.
declare -gA _UI_CACHE=() _UI_CACHE_TS=()
_tg_ui_cached() {
    local key="$1" ttl="$2"
    shift 2
    local now
    printf -v now '%(%s)T' -1
    if [[ -z "${_UI_CACHE_TS[$key]:-}" ]] || (( now - _UI_CACHE_TS[$key] >= ttl )); then
        _UI_CACHE[$key]="$("$@" 2>/dev/null || true)"
        _UI_CACHE_TS[$key]="$now"
    fi
    _UI_CACHE_OUT="${_UI_CACHE[$key]}"
}

_tg_ui_cache_clear() {
    _UI_CACHE=()
    _UI_CACHE_TS=()
}

_tg_ui_collect_db_data() {
    local task_limit="${1:-8}"
    local show_all_tasks="${2:-false}"
    local search_query="${3:-}"

    _DB_ONLINE="false"
    _DB_ACTIVE_BACKEND="none"
    _UI_TASK_ROWS=()
    _UI_TASKS_DONE=0
    _UI_TASKS_TOTAL=0
    _UI_TOP_TASK_ID=""
    _UI_TOP_TASK_TITLE="No active tasks"
    _UI_ACTIVITY_ROWS=()

    local backend=""
    if declare -F tg_db_resolve_backend >/dev/null 2>&1 && tg_db_resolve_backend >/dev/null 2>&1; then
        backend="$_TG_RESOLVED_BACKEND"
    fi
    if [[ -z "$backend" ]]; then
        return 0
    fi
    _DB_ACTIVE_BACKEND="$backend"

    if [[ "$backend" == "sqlite" ]]; then
        local q_search=""
        [[ -n "$search_query" ]] && q_search="$(tg_sqlite_quote "$search_query")"
        local show_filter="t.status IN ('pending', 'in_progress') OR (t.status = 'completed' AND date(t.completed_at, 'localtime') = date('now', 'localtime'))"
        [[ "$show_all_tasks" == "true" ]] && show_filter="1=1"
        local search_filter="1=1"
        [[ -n "$search_query" ]] && search_filter="(LOWER(t.title) LIKE '%' || LOWER(${q_search}) || '%' OR LOWER(COALESCE(t.description, '')) LIKE '%' || LOWER(${q_search}) || '%')"

        local combined
        if ! combined="$(
            _tg_ui_quiet_sqlite "
                SELECT 'COUNTS',
                    COALESCE(SUM(CASE WHEN status = 'completed' AND date(completed_at, 'localtime') = date('now', 'localtime') THEN 1 ELSE 0 END), 0),
                    COALESCE(SUM(CASE WHEN status IN ('pending', 'in_progress') OR (status = 'completed' AND date(completed_at, 'localtime') = date('now', 'localtime')) THEN 1 ELSE 0 END), 0),
                    '', '', '', ''
                FROM tasks;

                SELECT 'TOP', CAST(id AS TEXT), title, '', '', '', ''
                FROM tasks
                WHERE status IN ('pending', 'in_progress')
                ORDER BY
                    CASE priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
                    CASE WHEN deadline IS NULL THEN 1 ELSE 0 END ASC,
                    datetime(deadline) ASC,
                    id ASC
                LIMIT 1;

                SELECT 'TASK', CAST(t.id AS TEXT), t.title, t.priority, t.status,
                    CASE
                        WHEN t.deadline IS NULL THEN '-'
                        WHEN datetime(t.deadline) < datetime('now') AND t.status IN ('pending', 'in_progress') THEN 'Overdue'
                        WHEN date(t.deadline, 'localtime') = date('now', 'localtime') THEN 'Today'
                        WHEN date(t.deadline, 'localtime') = date('now', 'localtime', '+1 day') THEN 'Tmrw'
                        ELSE strftime('%m-%d', t.deadline, 'localtime')
                    END,
                    COALESCE(c.name, '-')
                FROM tasks t
                LEFT JOIN categories c ON c.id = t.category_id
                WHERE (${show_filter}) AND (${search_filter})
                ORDER BY
                    CASE WHEN t.status = 'completed' THEN 1 WHEN t.status = 'cancelled' THEN 2 ELSE 0 END ASC,
                    CASE t.priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
                    CASE WHEN t.deadline IS NULL THEN 1 ELSE 0 END ASC,
                    datetime(t.deadline) ASC,
                    t.id ASC
                LIMIT ${task_limit};

                SELECT 'ACT',
                       CASE WHEN date(ts, 'localtime') = date('now', 'localtime')
                            THEN strftime('%H:%M', ts, 'localtime')
                            ELSE strftime('%m-%d', ts, 'localtime') END,
                       tag, summary, '', '', ''
                FROM (
                    SELECT completed_at AS ts, 'Task' AS tag, 'Completed: ' || title AS summary
                    FROM tasks WHERE status = 'completed' AND completed_at IS NOT NULL
                    UNION ALL
                    SELECT created_at AS ts, 'Task' AS tag, 'Created: ' || title AS summary
                    FROM tasks
                    UNION ALL
                    SELECT started_at AS ts, 'Focus' AS tag,
                           CAST(planned_minutes AS TEXT) || ' min session (' || status || ')' AS summary
                    FROM focus_sessions
                    UNION ALL
                    SELECT created_at AS ts, 'Alert' AS tag, message AS summary
                    FROM alert_events
                ) feed
                ORDER BY datetime(ts) DESC
                LIMIT 8;
            " -noheader -separator $'\x1f'
        )"; then
            return 0
        fi

        _DB_ONLINE="true"
        local line rec_type f1 f2 f3 f4 f5 f6
        while IFS=$'\x1f' read -r rec_type f1 f2 f3 f4 f5 f6; do
            case "$rec_type" in
                COUNTS) _UI_TASKS_DONE="${f1:-0}"; _UI_TASKS_TOTAL="${f2:-0}" ;;
                TOP)    _UI_TOP_TASK_ID="$f1"; [[ -n "$f2" ]] && _UI_TOP_TASK_TITLE="$f2" ;;
                TASK)   _UI_TASK_ROWS+=("${f1}"$'\x1f'"${f2}"$'\x1f'"${f3}"$'\x1f'"${f4}"$'\x1f'"${f5}"$'\x1f'"${f6}") ;;
                ACT)    _UI_ACTIVITY_ROWS+=("${f1}"$'\x1f'"${f2}"$'\x1f'"${f3}") ;;
                *) ;;
            esac
        done <<< "$combined"
        return 0
    fi

    local combined
    if ! combined="$(
        _tg_ui_quiet_psql -t -A -F $'\x1f' \
            -v task_limit="$task_limit" \
            -v show_all="$show_all_tasks" \
            -v search_q="$search_query" \
            -f - <<'SQL'
SELECT 'COUNTS',
    COUNT(*) FILTER (WHERE status = 'completed' AND completed_at::date = CURRENT_DATE)::TEXT,
    COUNT(*) FILTER (
        WHERE status IN ('pending', 'in_progress')
           OR (status = 'completed' AND completed_at::date = CURRENT_DATE)
    )::TEXT,
    '', '', '', ''
FROM tasks;

SELECT 'TOP', id::TEXT, title, '', '', '', ''
FROM tasks
WHERE status IN ('pending', 'in_progress')
ORDER BY
    CASE priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
    deadline ASC NULLS LAST,
    id ASC
LIMIT 1;

SELECT 'TASK', t.id::TEXT, t.title, t.priority, t.status,
    CASE
        WHEN t.deadline IS NULL THEN '-'
        WHEN t.deadline < NOW() AND t.status IN ('pending', 'in_progress') THEN 'Overdue'
        WHEN t.deadline::date = CURRENT_DATE THEN 'Today'
        WHEN t.deadline::date = CURRENT_DATE + 1 THEN 'Tmrw'
        ELSE TO_CHAR(t.deadline, 'MM-DD')
    END,
    COALESCE(c.name, '-')
FROM tasks t
LEFT JOIN categories c ON c.id = t.category_id
WHERE
    (
        :'show_all' = 'true'
        OR t.status IN ('pending', 'in_progress')
        OR (t.status = 'completed' AND t.completed_at::date = CURRENT_DATE)
    )
    AND (
        :'search_q' = ''
        OR t.title ILIKE '%' || :'search_q' || '%'
        OR COALESCE(t.description, '') ILIKE '%' || :'search_q' || '%'
    )
ORDER BY
    CASE WHEN t.status = 'completed' THEN 1 WHEN t.status = 'cancelled' THEN 2 ELSE 0 END ASC,
    CASE t.priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
    t.deadline ASC NULLS LAST,
    t.id ASC
LIMIT :'task_limit'::INTEGER;

SELECT 'ACT',
       CASE WHEN ts::date = CURRENT_DATE THEN TO_CHAR(ts, 'HH24:MI') ELSE TO_CHAR(ts, 'MM-DD') END,
       tag, summary, '', '', ''
FROM (
    SELECT completed_at AS ts, 'Task' AS tag, 'Completed: ' || title AS summary
    FROM tasks WHERE status = 'completed' AND completed_at IS NOT NULL
    UNION ALL
    SELECT created_at AS ts, 'Task' AS tag, 'Created: ' || title AS summary
    FROM tasks
    UNION ALL
    SELECT started_at AS ts, 'Focus' AS tag, planned_minutes::TEXT || ' min session (' || status || ')' AS summary
    FROM focus_sessions
    UNION ALL
    SELECT created_at AS ts, 'Alert' AS tag, message AS summary
    FROM alert_events
) feed
ORDER BY ts DESC
LIMIT 8;
SQL
    )"; then
        if _tg_ui_quiet_psql -t -A -c "SELECT 1;" </dev/null >/dev/null; then
            _DB_ONLINE="true"
            _UI_TOP_TASK_TITLE="Run 'tg db migrate' to initialize tables"
        fi
        return 0
    fi

    _DB_ONLINE="true"
    local line rec_type f1 f2 f3 f4 f5 f6
    while IFS=$'\x1f' read -r rec_type f1 f2 f3 f4 f5 f6; do
        case "$rec_type" in
            COUNTS)
                _UI_TASKS_DONE="${f1:-0}"
                _UI_TASKS_TOTAL="${f2:-0}"
                ;;
            TOP)
                _UI_TOP_TASK_ID="$f1"
                [[ -n "$f2" ]] && _UI_TOP_TASK_TITLE="$f2"
                ;;
            TASK)
                _UI_TASK_ROWS+=("${f1}"$'\x1f'"${f2}"$'\x1f'"${f3}"$'\x1f'"${f4}"$'\x1f'"${f5}"$'\x1f'"${f6}")
                ;;
            ACT)
                _UI_ACTIVITY_ROWS+=("${f1}"$'\x1f'"${f2}"$'\x1f'"${f3}")
                ;;
            *) ;;
        esac
    done <<< "$combined"
}

# ---------------------------------------------------------------------------
# Focus timer: a view over the shared, persisted focus module (focus.sh), so a
# session started here keeps running after the dashboard closes and is visible
# to `tg focus status` (and vice versa).
# ---------------------------------------------------------------------------

_tg_ui_focus_init() {
    _FOCUS_PLANNED_MIN="${TG_FOCUS_MINUTES:-50}"
    if [[ ! "$_FOCUS_PLANNED_MIN" =~ ^[1-9][0-9]*$ ]]; then
        _FOCUS_PLANNED_MIN=50
    fi
    _FOCUS_TASK_ID=""
    _FOCUS_TASK_TITLE=""
    _tg_ui_focus_sync
}

# Mirror the persisted session into the _FOCUS_* view variables.
_tg_ui_focus_sync() {
    if tg_focus_load 2>/dev/null; then
        _FOCUS_STATE="$_FS_STATE"
        _FOCUS_REMAINING_SEC="$_FS_REMAINING"
        _FOCUS_ELAPSED_SEC="$_FS_ELAPSED"
        _FOCUS_SESSION_MIN="$_FS_PLANNED_MIN"
        _FOCUS_SESSION_TITLE="${_FS_TASK_TITLE:-(no task)}"
    else
        _FOCUS_STATE="idle"
        _FOCUS_REMAINING_SEC=$(( _FOCUS_PLANNED_MIN * 60 ))
        _FOCUS_ELAPSED_SEC=0
        _FOCUS_SESSION_MIN="$_FOCUS_PLANNED_MIN"
        _FOCUS_SESSION_TITLE=""
    fi
}

# Title shown in focus panels: the running session's task, else the chosen/top task.
_tg_ui_focus_target_title() {
    if [[ "$_FOCUS_STATE" != "idle" ]]; then
        printf '%s' "$_FOCUS_SESSION_TITLE"
    else
        printf '%s' "${_FOCUS_TASK_TITLE:-$_UI_TOP_TASK_TITLE}"
    fi
}

_tg_ui_focus_format_mmss() {
    local secs="$1"
    (( secs < 0 )) && secs=0
    printf '%02d : %02d' "$(( secs / 60 ))" "$(( secs % 60 ))"
}

# Strip the "[timestamp] [LEVEL] " prefix from a captured log line.
_tg_ui_clean_err() {
    local msg="$1"
    msg="${msg##*$'\n'}"
    msg="${msg##*\] }"
    printf '%s' "$msg"
}

_tg_ui_focus_tick() {
    if tg_focus_autocomplete 2>/dev/null; then
        _UI_STATUS_MSG="Focus session complete: $(tg_format_duration "$_FS_LAST_ELAPSED") focused. Take a ${TG_BREAK_MINUTES:-10}-minute break."
        _tg_ui_cache_clear
        printf '\a'
    fi
    _tg_ui_focus_sync
}

_tg_ui_focus_start_or_toggle() {
    _tg_ui_focus_sync
    local err=""

    case "$_FOCUS_STATE" in
        idle)
            if [[ -z "$_FOCUS_TASK_ID" && -n "$_UI_TOP_TASK_ID" ]]; then
                _FOCUS_TASK_ID="$_UI_TOP_TASK_ID"
                _FOCUS_TASK_TITLE="$_UI_TOP_TASK_TITLE"
            fi
            if err="$(tg_focus_begin "$_FOCUS_TASK_ID" "$_FOCUS_PLANNED_MIN" 2>&1 >/dev/null)"; then
                _UI_STATUS_MSG="Focus timer started (${_FOCUS_PLANNED_MIN}m${_FOCUS_TASK_TITLE:+ on $_FOCUS_TASK_TITLE})."
            else
                _UI_STATUS_MSG="Could not start focus: $(_tg_ui_clean_err "$err")"
            fi
            ;;
        running)
            tg_focus_pause >/dev/null 2>&1 || true
            _UI_STATUS_MSG="Focus timer paused at $(_tg_ui_focus_format_mmss "$_FOCUS_REMAINING_SEC")."
            ;;
        paused)
            tg_focus_resume >/dev/null 2>&1 || true
            _UI_STATUS_MSG="Focus timer resumed."
            ;;
    esac
    _tg_ui_focus_sync
    _tg_ui_cache_clear
}

_tg_ui_focus_stop() {
    _tg_ui_focus_sync
    if [[ "$_FOCUS_STATE" == "idle" ]]; then
        _UI_STATUS_MSG="No focus session running."
        return 0
    fi
    local final_status="interrupted"
    (( _FOCUS_REMAINING_SEC <= 0 )) && final_status="completed"
    if tg_focus_end "$final_status" >/dev/null 2>&1; then
        _UI_STATUS_MSG="Stopped focus session ($(tg_format_duration "$_FS_LAST_ELAPSED") logged as ${final_status})."
    else
        _UI_STATUS_MSG="Failed to save focus session; run 'tg focus stop' from a shell."
    fi
    _tg_ui_focus_sync
    _tg_ui_cache_clear
}

# ---------------------------------------------------------------------------
# Panel builders
# ---------------------------------------------------------------------------

_tg_ui_format_priority_badge() {
    local priority="$1"
    case "$priority" in
        critical) printf '%sCrit%s' "$_UI_RED" "$_UI_RST" ;;
        high)     printf '%sHigh%s' "$_UI_RED" "$_UI_RST" ;;
        medium)   printf '%sMed %s' "$_UI_YELLOW" "$_UI_RST" ;;
        low)      printf '%sLow %s' "$_UI_BLUE" "$_UI_RST" ;;
        *)        printf '%-4s' "$priority" ;;
    esac
}

_tg_ui_render_box_line() {
    local left="$1"
    local right="$2"
    local lw="$3"
    local rw="$4"
    printf '%s│%s %s %s│%s %s %s│%s\033[K\n' \
        "$_UI_BORDER" "$_UI_RST" \
        "$(_tg_ui_pad_visible "$left" "$lw")" \
        "$_UI_BORDER" "$_UI_RST" \
        "$(_tg_ui_pad_visible "$right" "$rw")" \
        "$_UI_BORDER" "$_UI_RST"
}

_tg_ui_build_sidebar_lines() {
    local active_view="$1"
    local sw="$2"
    local target_rows="$3"
    local -n out_lines=$4
    out_lines=()

    local -a items=(
        "1:Dashboard"
        "2:Tasks"
        "3:Focus Mode"
        "4:System Monitor"
        "5:AI Assistant"
        "6:Reports"
        "A:Alerts"
        "?:Help"
        "Q:Quit"
    )

    local entry key label line
    for entry in "${items[@]}"; do
        key="${entry%%:*}"
        label="${entry#*:}"
        if [[ "$key" == "$active_view" ]]; then
            line="${_UI_ACTIVE_BG} ▸ [${key}] $(_tg_ui_pad_visible "$label" "$((sw - 7))")${_UI_RST}"
        else
            line="   ${_UI_DIM}[${key}]${_UI_RST} $(_tg_ui_truncate "$label" "$((sw - 7))")"
        fi
        out_lines+=("$line")
    done

    # Push footer motto to bottom of sidebar to fill full window height
    local footer_needed=3
    while (( ${#out_lines[@]} + footer_needed < target_rows )); do
        out_lines+=("")
    done

    out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$sw")${_UI_RST}")
    out_lines+=("${_UI_DIM}Stay Focused.${_UI_RST}")
    out_lines+=("${_UI_DIM}Be Productive.${_UI_RST}")
}

_tg_ui_build_tasks_panel() {
    local pw="$1"
    local max_rows="$2"
    local selected_idx="$3"
    local -n out_lines=$4
    out_lines=()

    local heading="Today's Tasks"
    local count_text="${_UI_TASKS_DONE} / ${_UI_TASKS_TOTAL} Completed"
    if (( ${#heading} + 1 + ${#count_text} > pw )); then
        heading="Tasks"
        count_text="${_UI_TASKS_DONE}/${_UI_TASKS_TOTAL} Done"
    fi
    local title_left="${_UI_GREEN}${heading}${_UI_RST}"
    local spacer=$(( pw - ${#heading} - ${#count_text} ))
    (( spacer < 1 )) && spacer=1
    out_lines+=("${title_left}$(printf '%*s' "$spacer" "")${_UI_GREEN_SOFT}${count_text}${_UI_RST}")
    out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$pw")${_UI_RST}")

    local list_slots=$(( max_rows - 3 ))
    (( list_slots < 3 )) && list_slots=3

    if [[ "$_DB_ONLINE" != "true" ]]; then
        out_lines+=("${_UI_YELLOW}$(_tg_ui_truncate "Database unavailable (${TG_DB_BACKEND:-auto} mode)" "$pw")${_UI_RST}")
        out_lines+=("${_UI_DIM}$(_tg_ui_truncate "Check .env or run: tg db check" "$pw")${_UI_RST}")
        while (( ${#out_lines[@]} < max_rows - 1 )); do
            out_lines+=("")
        done
        out_lines+=("${_UI_DIM}$(_tg_ui_truncate "+ [a] Add task (requires DB)" "$pw")${_UI_RST}")
        return 0
    fi

    local due_w=7 gap_w=2
    if (( pw < 34 )); then
        due_w=5
        gap_w=1
    fi
    local title_max=$(( pw - (5 + gap_w + 4 + gap_w + due_w) ))
    (( title_max < 5 )) && title_max=5

    if (( ${#_UI_TASK_ROWS[@]} == 0 )); then
        out_lines+=("${_UI_DIM}$(_tg_ui_truncate "No tasks yet — list is clear." "$pw")${_UI_RST}")
        out_lines+=("${_UI_DIM}$(_tg_ui_truncate "Press [a] to add your first task." "$pw")${_UI_RST}")
    else
        local idx=0 shown=0 row id title priority status due_label _cat check_box styled_title badge due_col row_prefix pad_gap
        local offset=0
        (( selected_idx >= list_slots )) && offset=$(( selected_idx - list_slots + 1 ))
        pad_gap="$(printf '%*s' "$gap_w" "")"
        for row in "${_UI_TASK_ROWS[@]}"; do
            if (( idx < offset )); then idx=$(( idx + 1 )); continue; fi
            (( shown >= list_slots )) && break
            shown=$(( shown + 1 ))
            IFS=$'\x1f' read -r id title priority status due_label _cat <<< "$row"
            title="$(_tg_ui_truncate "$title" "$title_max")"
            badge="$(_tg_ui_format_priority_badge "$priority")"
            due_col="$(printf "%-${due_w}s" "$(_tg_ui_truncate "$due_label" "$due_w")")"

            if [[ "$status" == "completed" ]]; then
                check_box="${_UI_GREEN}[✓]${_UI_RST}"
                styled_title="${_UI_DIM}${_UI_STRIKE}$(_tg_ui_pad_visible "$title" "$title_max")${_UI_RST}"
            else
                check_box="[ ]"
                styled_title="$(_tg_ui_pad_visible "$title" "$title_max")"
            fi

            if (( idx == selected_idx )); then
                row_prefix="${_UI_GREEN}▸${_UI_RST}"
            else
                row_prefix=" "
            fi

            if [[ "$due_label" == "Overdue" && "$status" != "completed" ]]; then
                due_col="${_UI_RED}${due_col}"
            else
                due_col="${_UI_DIM}${due_col}"
            fi
            out_lines+=("${row_prefix}${check_box} ${styled_title}${pad_gap}${badge}${pad_gap}${due_col}${_UI_RST}")
            idx=$(( idx + 1 ))
        done
    fi

    while (( ${#out_lines[@]} < max_rows - 1 )); do
        out_lines+=("")
    done

    local task_hint="+ [a] Add  [e] Edit  [x] Done  [i] Start  [d] Del  [j/k]"
    (( pw < 44 )) && task_hint="+ [a] Add  [x] Done  [j/k]"
    out_lines+=("${_UI_DIM}$(_tg_ui_truncate "$task_hint" "$pw")${_UI_RST}")
}

_tg_ui_build_system_panel() {
    local pw="$1"
    local max_rows="$2"
    local -n out_lines=$3
    out_lines=()

    out_lines+=("${_UI_CYAN}System Overview${_UI_RST}")
    out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$pw")${_UI_RST}")

    if (( pw >= 40 )); then
        local bar_w=10
        (( pw >= 46 )) && bar_w=14
        local cpu_bar mem_bar disk_bar
        cpu_bar="$(_tg_ui_bar "$_SYS_CPU_PCT" "$bar_w")"
        mem_bar="$(_tg_ui_bar "$_SYS_MEM_PCT" "$bar_w")"
        disk_bar="$(_tg_ui_bar "$_SYS_DISK_PCT" "$bar_w")"

        out_lines+=("CPU Usage    : $(printf '%-12s' "${_SYS_CPU_PCT}%") ${cpu_bar}")
        out_lines+=("Memory Usage : $(printf '%-12s' "$(_tg_ui_truncate "$_SYS_MEM_LABEL" 12)") ${mem_bar}")
        out_lines+=("Disk Usage   : $(printf '%-12s' "${_SYS_DISK_PCT}%") ${disk_bar}")
        out_lines+=("Load Average : ${_UI_WHITE}$(_tg_ui_truncate "$_SYS_LOAD" "$((pw - 15))")${_UI_RST}")
        out_lines+=("Uptime       : ${_UI_WHITE}$(_tg_ui_truncate "$_SYS_UPTIME" "$((pw - 15))")${_UI_RST}")
        out_lines+=("Network      : ${_UI_GREEN_SOFT}$(_tg_ui_truncate "$_SYS_NET_LABEL" "$((pw - 15))")${_UI_RST}")
    else
        local bar_w=6
        (( pw >= 32 )) && bar_w=8
        local cpu_bar mem_bar disk_bar
        cpu_bar="$(_tg_ui_bar "$_SYS_CPU_PCT" "$bar_w")"
        mem_bar="$(_tg_ui_bar "$_SYS_MEM_PCT" "$bar_w")"
        disk_bar="$(_tg_ui_bar "$_SYS_DISK_PCT" "$bar_w")"

        out_lines+=("CPU  : $(printf '%-11s' "${_SYS_CPU_PCT}%") ${cpu_bar}")
        out_lines+=("Mem  : $(printf '%-11s' "$(_tg_ui_truncate "$_SYS_MEM_LABEL" 11)") ${mem_bar}")
        out_lines+=("Disk : $(printf '%-11s' "${_SYS_DISK_PCT}%") ${disk_bar}")
        out_lines+=("Load : ${_UI_WHITE}$(_tg_ui_truncate "$_SYS_LOAD" "$((pw - 7))")${_UI_RST}")
        out_lines+=("Up   : ${_UI_WHITE}$(_tg_ui_truncate "$_SYS_UPTIME" "$((pw - 7))")${_UI_RST}")
        out_lines+=("Net  : ${_UI_GREEN_SOFT}$(_tg_ui_truncate "$_SYS_NET_LABEL" "$((pw - 7))")${_UI_RST}")
    fi

    while (( ${#out_lines[@]} < max_rows )); do
        out_lines+=("")
    done
}

_tg_ui_build_focus_panel() {
    local pw="$1"
    local -n out_lines=$2
    out_lines=()

    local timer_text
    timer_text="$(_tg_ui_focus_format_mmss "$_FOCUS_REMAINING_SEC")"
    local target_name
    target_name="$(_tg_ui_focus_target_title)"
    local focus_target
    focus_target="$(_tg_ui_truncate "Focus on: ${target_name}" "$((pw - 2))")"

    local state_badge btn_label
    case "$_FOCUS_STATE" in
        running)
            state_badge="${_UI_GREEN}● RUNNING${_UI_RST}"
            btn_label="[ ⏸ Pause (Space) | ■ Stop (S) ]"
            ;;
        paused)
            state_badge="${_UI_YELLOW}● PAUSED${_UI_RST}"
            btn_label="[ ▶ Resume (Space) | ■ Stop (S) ]"
            ;;
        *)
            state_badge="${_UI_DIM}○ READY${_UI_RST}"
            btn_label="[ ▶ Start ${_FOCUS_PLANNED_MIN}m Focus (Space) ]"
            ;;
    esac

    out_lines+=("${_UI_CYAN}Focus Mode${_UI_RST}  ${state_badge}")
    out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$pw")${_UI_RST}")
    out_lines+=("${_UI_BOLD}${_UI_WHITE}        ${timer_text}${_UI_RST}")
    out_lines+=("  ${_UI_GREEN_SOFT}${focus_target}${_UI_RST}")
    out_lines+=("  ${_UI_GREEN}$(_tg_ui_truncate "$btn_label" "$((pw - 2))")${_UI_RST}")
}

_tg_ui_build_ai_panel() {
    local pw="$1"
    local -n out_lines=$2
    out_lines=()

    local model_label="${TG_OLLAMA_MODEL:-unset}"
    out_lines+=("${_UI_CYAN}AI Assistant${_UI_RST} ${_UI_DIM}($( _tg_ui_truncate "$model_label" "$((pw - 15))" ))${_UI_RST}")
    out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$pw")${_UI_RST}")
    out_lines+=("${_UI_GREEN_SOFT}$(_tg_ui_truncate "> How can I help you today?" "$pw")${_UI_RST}")
    out_lines+=("${_UI_DIM}$(_tg_ui_truncate "  Host: ${TG_OLLAMA_HOST:-http://127.0.0.1:11434}" "$pw")${_UI_RST}")
    out_lines+=("${_UI_DIM}$(_tg_ui_truncate "  [5] AI screen: [p] ask, [P] plan my day" "$pw")${_UI_RST}")
}

_tg_ui_build_activity_panel() {
    local pw="$1"
    local max_rows="$2"
    local -n out_lines=$3
    out_lines=()

    out_lines+=("${_UI_GREEN}Recent Activity${_UI_RST}")
    out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$pw")${_UI_RST}")

    local feed_slots=$(( max_rows - 2 ))
    (( feed_slots < 2 )) && feed_slots=2

    if [[ "$_DB_ONLINE" != "true" ]]; then
        out_lines+=("${_UI_DIM}  Database unavailable; run 'tg db check' to see task, focus, and alert activity.${_UI_RST}")
    elif (( ${#_UI_ACTIVITY_ROWS[@]} == 0 )); then
        out_lines+=("${_UI_DIM}  No activity recorded yet. Press [a] to add a task.${_UI_RST}")
    else
        local i=0 arow ts_label tag summary tag_colored
        for arow in "${_UI_ACTIVITY_ROWS[@]}"; do
            (( i >= feed_slots )) && break
            IFS=$'\x1f' read -r ts_label tag summary <<< "$arow"
            case "$tag" in
                Task)  tag_colored="${_UI_GREEN}[Task] ${_UI_RST}" ;;
                Focus) tag_colored="${_UI_CYAN}[Focus]${_UI_RST}" ;;
                Alert) tag_colored="${_UI_YELLOW}[Alert]${_UI_RST}" ;;
                *)     tag_colored="[${tag}]" ;;
            esac
            out_lines+=("  ${_UI_DIM}${ts_label}${_UI_RST}  ${tag_colored} $(_tg_ui_truncate "$summary" "$((pw - 18))")")
            i=$(( i + 1 ))
        done
    fi

    while (( ${#out_lines[@]} < max_rows )); do
        out_lines+=("")
    done
}

# ---------------------------------------------------------------------------
# Workable sub-screens ([2]..[6], [A], [?])
# ---------------------------------------------------------------------------

# Data providers for sub-screens (called through _tg_ui_cached).
_tg_ui_q_focus_history() {
    if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
        _tg_ui_quiet_sqlite "
            SELECT
                f.id,
                COALESCE(SUBSTR(t.title, 1, 32), '(no task)') AS task,
                CAST(f.planned_minutes AS TEXT) || 'm' AS plan,
                COALESCE(CAST(f.actual_seconds / 60 AS TEXT) || 'm', '-') AS actual,
                f.status,
                strftime('%Y-%m-%d %H:%M', f.started_at, 'localtime') AS started
            FROM focus_sessions f
            LEFT JOIN tasks t ON t.id = f.task_id
            ORDER BY datetime(f.started_at) DESC
            LIMIT 8;
        " -header -column
    else
        _tg_ui_quiet_psql -P "null=-" -f - <<'SQL'
SELECT
    f.id,
    COALESCE(LEFT(t.title, 32), '(no task)') AS task,
    f.planned_minutes || 'm' AS plan,
    COALESCE((f.actual_seconds / 60)::TEXT || 'm', '-') AS actual,
    f.status,
    TO_CHAR(f.started_at, 'YYYY-MM-DD HH24:MI') AS started
FROM focus_sessions f
LEFT JOIN tasks t ON t.id = f.task_id
ORDER BY f.started_at DESC
LIMIT 8;
SQL
    fi
}

_tg_ui_q_reports() {
    if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
        _tg_ui_quiet_sqlite "
            SELECT
                COALESCE(SUM(CASE WHEN status = 'pending' THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN status = 'in_progress' THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN status = 'completed' THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN status IN ('pending','in_progress') AND deadline IS NOT NULL AND datetime(deadline) < datetime('now') THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN status = 'completed' AND datetime(completed_at) >= datetime('now', '-7 days') THEN 1 ELSE 0 END), 0),
                COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE date(started_at, 'localtime') = date('now', 'localtime')), 0),
                COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE datetime(started_at) >= datetime('now', '-7 days')), 0),
                COALESCE((SELECT COUNT(*) FROM alert_events WHERE acknowledged_at IS NULL), 0),
                COALESCE((SELECT COUNT(*) FROM reminders WHERE is_sent = 0), 0)
            FROM tasks;
        " -noheader -separator $'\x1f'
    else
        _tg_ui_quiet_psql -t -A -F $'\x1f' -f - <<'SQL'
SELECT
    COUNT(*) FILTER (WHERE status = 'pending'),
    COUNT(*) FILTER (WHERE status = 'in_progress'),
    COUNT(*) FILTER (WHERE status = 'completed'),
    COUNT(*) FILTER (WHERE status IN ('pending','in_progress') AND deadline IS NOT NULL AND deadline < NOW()),
    COUNT(*) FILTER (WHERE status = 'completed' AND completed_at >= NOW() - INTERVAL '7 days'),
    COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE started_at::date = CURRENT_DATE), 0),
    COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE started_at >= NOW() - INTERVAL '7 days'), 0),
    (SELECT COUNT(*) FROM alert_events WHERE acknowledged_at IS NULL),
    (SELECT COUNT(*) FROM reminders WHERE NOT is_sent)
FROM tasks;
SQL
    fi
}

_tg_ui_q_alerts() {
    if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
        _tg_ui_quiet_sqlite "
            SELECT id, severity, SUBSTR(message, 1, 56) AS message,
                   strftime('%m-%d %H:%M', created_at, 'localtime') AS created,
                   CASE WHEN acknowledged_at IS NULL THEN '' ELSE 'ack' END AS ack
            FROM alert_events
            ORDER BY datetime(created_at) DESC
            LIMIT 6;
        " -header -column
    else
        _tg_ui_quiet_psql -f - <<'SQL'
SELECT id, severity, LEFT(message, 56) AS message,
       TO_CHAR(created_at, 'MM-DD HH24:MI') AS created,
       CASE WHEN acknowledged_at IS NULL THEN '' ELSE 'ack' END AS ack
FROM alert_events
ORDER BY created_at DESC
LIMIT 6;
SQL
    fi
}

_tg_ui_q_ollama() {
    local url="${TG_OLLAMA_HOST:-http://127.0.0.1:11434}"
    url="${url%/}"
    if command -v curl >/dev/null 2>&1 && curl -sf --max-time 1 "${url}/api/tags" >/dev/null 2>&1; then
        local models=""
        command -v jq >/dev/null 2>&1 && models="$(curl -sf --max-time 1 "${url}/api/tags" | jq -r '.models[].name' 2>/dev/null | tr '\n' ' ')"
        printf 'Online\x1f%s' "$models"
    else
        printf "Offline (start 'ollama serve' locally to enable)\x1f"
    fi
}

_tg_ui_q_processes() {
    ps -eo pid,user:10,comm:20,%cpu,%mem,etime --sort=-%cpu 2>/dev/null | head -n "$1"
}

_tg_ui_subscreen_footer() {
    local mw="$1" body_rows="$2" hint="$3"
    local -n _out=$4
    while (( ${#_out[@]} < body_rows - 2 )); do
        _out+=("")
    done
    _out+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
    _out+=("${_UI_DIM}$(_tg_ui_truncate "$hint" "$mw")${_UI_RST}")
}

_tg_ui_render_subscreen() {
    local view="$1"
    local mw="$2"
    local body_rows="$3"
    local selected_idx="$4"
    local show_all="$5"
    local search_q="$6"
    local -n out_lines=$7
    out_lines=()

    case "$view" in
        2)
            local filter_tag="Active"
            [[ "$show_all" == "true" ]] && filter_tag="All"
            local search_tag=""
            [[ -n "$search_q" ]] && search_tag=" | Search: '${search_q}'"
            out_lines+=("${_UI_GREEN}Task Manager${_UI_RST} ${_UI_DIM}[${filter_tag}${search_tag}]${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")

            if [[ "$_DB_ONLINE" != "true" ]]; then
                out_lines+=("${_UI_YELLOW}Database offline. Run: tg db check${_UI_RST}")
            elif (( ${#_UI_TASK_ROWS[@]} == 0 )); then
                out_lines+=("${_UI_DIM}No matching tasks. Press [a] to add or [v] to toggle all/active.${_UI_RST}")
            else
                local id_w=4 cat_w=12 prio_w=8 stat_w=11 due_w=8
                local title_w=$(( mw - id_w - cat_w - prio_w - stat_w - due_w - 8 ))
                (( title_w < 12 )) && title_w=12

                out_lines+=("${_UI_BOLD}  $(printf "%-${id_w}s %-${title_w}s %-${cat_w}s %-${prio_w}s %-${stat_w}s %-${due_w}s" \
                    "ID" "TITLE" "CATEGORY" "PRIORITY" "STATUS" "DUE")${_UI_RST}")

                local max_list=$(( body_rows - 5 ))
                (( max_list < 3 )) && max_list=3
                # Scroll so the selected row stays visible.
                local offset=0
                (( selected_idx >= max_list )) && offset=$(( selected_idx - max_list + 1 ))
                local idx=0 shown=0 row id title priority status due_label cat_name prefix line_body due_col
                for row in "${_UI_TASK_ROWS[@]}"; do
                    if (( idx < offset )); then idx=$(( idx + 1 )); continue; fi
                    (( shown >= max_list )) && break
                    IFS=$'\x1f' read -r id title priority status due_label cat_name <<< "$row"
                    title="$(_tg_ui_truncate "$title" "$title_w")"
                    cat_name="$(_tg_ui_truncate "$cat_name" "$cat_w")"
                    due_col="$(printf "%-${due_w}s" "$(_tg_ui_truncate "$due_label" "$due_w")")"
                    [[ "$due_label" == "Overdue" ]] && due_col="${_UI_RED}${due_col}${_UI_RST}"
                    if (( idx == selected_idx )); then
                        prefix="${_UI_GREEN}▸ ${_UI_RST}"
                    else
                        prefix="  "
                    fi
                    line_body="$(printf "%-${id_w}s %-${title_w}s %-${cat_w}s %-${prio_w}s %-${stat_w}s " \
                        "$id" "$title" "$cat_name" "$priority" "$status")${due_col}"
                    if [[ "$status" == "completed" || "$status" == "cancelled" ]]; then
                        out_lines+=("${prefix}${_UI_DIM}$(_tg_ui_strip_ansi "$line_body")${_UI_RST}")
                    elif (( idx == selected_idx )); then
                        out_lines+=("${prefix}${_UI_SEL_BG}${line_body}${_UI_RST}")
                    else
                        out_lines+=("${prefix}${line_body}")
                    fi
                    idx=$(( idx + 1 )); shown=$(( shown + 1 ))
                done
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" \
                "[j/k] Move  [g/G] Top/Bottom  [x] Done/Reopen  [i] Start  [a] Add  [e] Edit  [d] Delete  [v] All/Active  [/] Search  [q] Back" out_lines
            ;;
        3)
            local state_label="${_FOCUS_STATE^^}" state_col="$_UI_DIM"
            [[ "$_FOCUS_STATE" == "running" ]] && state_col="$_UI_GREEN"
            [[ "$_FOCUS_STATE" == "paused" ]] && state_col="$_UI_YELLOW"
            out_lines+=("${_UI_CYAN}Focus Mode${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("  State           : ${state_col}${state_label}${_UI_RST}")
            local pct=0
            (( _FOCUS_SESSION_MIN > 0 )) && pct=$(( 100 * _FOCUS_ELAPSED_SEC / (_FOCUS_SESSION_MIN * 60) ))
            out_lines+=("  Timer           : ${_UI_BOLD}${_UI_GREEN}$(_tg_ui_focus_format_mmss "$_FOCUS_REMAINING_SEC")${_UI_RST}  $(_tg_ui_bar "$pct" 24)")
            out_lines+=("  Length          : session ${_FOCUS_SESSION_MIN} min, next ${_FOCUS_PLANNED_MIN} min (break ${TG_BREAK_MINUTES:-10} min)")
            out_lines+=("  Target Task     : ${_UI_WHITE}$(_tg_ui_truncate "$(_tg_ui_focus_target_title)" "$((mw - 20))")${_UI_RST}")
            out_lines+=("  ${_UI_DIM}Sessions keep running after you quit; manage them with 'tg focus status|stop'.${_UI_RST}")
            out_lines+=("")
            out_lines+=("${_UI_CYAN}Recent Focus Sessions:${_UI_RST}")
            if [[ "$_DB_ONLINE" == "true" ]]; then
                _tg_ui_cached "focus_hist" 5 _tg_ui_q_focus_history
                if [[ -n "$_UI_CACHE_OUT" ]]; then
                    local fline
                    while IFS= read -r fline; do
                        out_lines+=("  $(_tg_ui_truncate "$fline" "$((mw - 2))")")
                    done <<< "$_UI_CACHE_OUT"
                else
                    out_lines+=("  ${_UI_DIM}No focus sessions recorded yet.${_UI_RST}")
                fi
            else
                out_lines+=("  ${_UI_YELLOW}Database offline.${_UI_RST}")
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" \
                "[Space] Start/Pause/Resume  [S] Stop & save  [+/-] Length ±5 min  [t] Pick task  [q] Back" out_lines
            ;;
        4)
            out_lines+=("${_UI_CYAN}Linux System Monitor${_UI_RST} ${_UI_DIM}(live 1s refresh)${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("  CPU Usage    : $(printf '%-14s' "${_SYS_CPU_PCT}%") $(_tg_ui_bar "$_SYS_CPU_PCT" 24)")
            out_lines+=("  Memory Usage : $(printf '%-14s' "$_SYS_MEM_LABEL") $(_tg_ui_bar "$_SYS_MEM_PCT" 24) (${_SYS_MEM_PCT}%)")
            out_lines+=("  Disk (/)     : $(printf '%-14s' "${_SYS_DISK_PCT}%") $(_tg_ui_bar "$_SYS_DISK_PCT" 24)")
            out_lines+=("  Load Average : ${_SYS_LOAD}   |   Uptime: ${_SYS_UPTIME}")
            out_lines+=("  Network      : ${_SYS_NET_LABEL}")
            out_lines+=("")
            out_lines+=("${_UI_WHITE}Top Processes (by CPU):${_UI_RST}")
            local ps_limit=$(( body_rows - 12 ))
            (( ps_limit < 4 )) && ps_limit=4
            _tg_ui_cached "ps" 2 _tg_ui_q_processes "$ps_limit"
            local pline
            while IFS= read -r pline; do
                out_lines+=("  $(_tg_ui_truncate "$pline" "$((mw - 2))")")
            done <<< "$_UI_CACHE_OUT"
            _tg_ui_subscreen_footer "$mw" "$body_rows" "[r] Refresh now  [q] Back  [Q] Quit" out_lines
            ;;
        5)
            out_lines+=("${_UI_CYAN}Local AI Assistant (Ollama)${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            _tg_ui_cached "ollama" 15 _tg_ui_q_ollama
            local ollama_status models_list
            IFS=$'\x1f' read -r ollama_status models_list <<< "$_UI_CACHE_OUT"
            out_lines+=("  Endpoint : ${TG_OLLAMA_HOST:-http://127.0.0.1:11434}")
            out_lines+=("  Status   : ${ollama_status:-unknown}")
            out_lines+=("  Model    : ${TG_OLLAMA_MODEL:-auto (first installed)}")
            [[ -n "$models_list" ]] && out_lines+=("  Installed: $(_tg_ui_truncate "$models_list" "$((mw - 13))")")
            out_lines+=("")
            if [[ -n "${_UI_AI_LAST_REPLY:-}" ]]; then
                out_lines+=("${_UI_GREEN}Last AI Response:${_UI_RST}")
                local rline wrapped
                wrapped="$(printf '%s\n' "$_UI_AI_LAST_REPLY" | fold -s -w "$(( mw - 4 ))")"
                local max_reply=$(( body_rows - ${#out_lines[@]} - 3 ))
                local n=0
                while IFS= read -r rline; do
                    (( n >= max_reply )) && break
                    out_lines+=("  ${rline}")
                    n=$(( n + 1 ))
                done <<< "$wrapped"
            else
                out_lines+=("${_UI_DIM}  [p] ask anything, [P] plan my day from my tasks. Answers stay local and are never executed.${_UI_RST}")
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" "[p] Ask local AI  [P] Plan my day  [c] Clear  [q] Back" out_lines
            ;;
        6)
            out_lines+=("${_UI_GREEN}Productivity & System Reports${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            if [[ "$_DB_ONLINE" != "true" ]]; then
                out_lines+=("${_UI_YELLOW}Database offline. Run: tg db check${_UI_RST}")
            else
                _tg_ui_cached "reports" 10 _tg_ui_q_reports
                local r_pend r_prog r_done r_over r_wk_done r_f_today r_f_week r_unack r_rem
                IFS=$'\x1f' read -r r_pend r_prog r_done r_over r_wk_done r_f_today r_f_week r_unack r_rem <<< "$_UI_CACHE_OUT"
                local goal=$(( ${TG_FOCUS_MINUTES:-50} * 4 ))
                local goal_pct=$(( ${r_f_today:-0} * 100 / goal ))
                out_lines+=("  Pending tasks           : ${r_pend:-0}")
                out_lines+=("  In-progress tasks       : ${r_prog:-0}")
                out_lines+=("  Completed (all time)    : ${r_done:-0}")
                out_lines+=("  Completed (last 7 days) : ${r_wk_done:-0}")
                out_lines+=("  Overdue active tasks    : ${r_over:-0}")
                out_lines+=("  Focus minutes (today)   : ${r_f_today:-0} min  $(_tg_ui_bar "$goal_pct" 20) goal ${goal}m")
                out_lines+=("  Focus minutes (7 days)  : ${r_f_week:-0} min")
                out_lines+=("  Unacknowledged alerts   : ${r_unack:-0}")
                out_lines+=("  Pending reminders       : ${r_rem:-0}")
                out_lines+=("")
                out_lines+=("${_UI_DIM}  Full reports: tg report daily | tg report weekly${_UI_RST}")
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" "[r] Refresh  [q] Back  [Q] Quit" out_lines
            ;;
        A)
            out_lines+=("${_UI_YELLOW}Alerts & Threshold Evaluation${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            local cpu_t="${TG_CPU_THRESHOLD:-90}" mem_t="${TG_MEMORY_THRESHOLD:-90}" disk_t="${TG_DISK_THRESHOLD:-85}"
            local cpu_st="${_UI_GREEN}[OK]${_UI_RST}" mem_st="${_UI_GREEN}[OK]${_UI_RST}" disk_st="${_UI_GREEN}[OK]${_UI_RST}"
            (( _SYS_CPU_PCT >= cpu_t )) && cpu_st="${_UI_RED}[ALERT]${_UI_RST}"
            (( _SYS_MEM_PCT >= mem_t )) && mem_st="${_UI_RED}[ALERT]${_UI_RST}"
            (( _SYS_DISK_PCT >= disk_t )) && disk_st="${_UI_RED}[ALERT]${_UI_RST}"

            out_lines+=("  CPU    : ${_SYS_CPU_PCT}% / ${cpu_t}% threshold  ${cpu_st}")
            out_lines+=("  Memory : ${_SYS_MEM_PCT}% / ${mem_t}% threshold  ${mem_st}")
            out_lines+=("  Disk   : ${_SYS_DISK_PCT}% / ${disk_t}% threshold  ${disk_st}")
            out_lines+=("  Cooldown: ${TG_ALERT_COOLDOWN_MINUTES:-30}m  |  Desktop Notify: ${TG_NOTIFICATION_ENABLED:-true}")
            out_lines+=("")
            out_lines+=("${_UI_CYAN}Recent Alert Events:${_UI_RST}")
            if [[ "$_DB_ONLINE" == "true" ]]; then
                _tg_ui_cached "alerts" 5 _tg_ui_q_alerts
                if [[ -n "$_UI_CACHE_OUT" ]]; then
                    local al_line
                    while IFS= read -r al_line; do
                        out_lines+=("  $(_tg_ui_truncate "$al_line" "$((mw - 2))")")
                    done <<< "$_UI_CACHE_OUT"
                else
                    out_lines+=("  ${_UI_DIM}No alerts recorded. Run 'tg alerts check' or 'tg alerts enable'.${_UI_RST}")
                fi
            fi
            _tg_ui_subscreen_footer "$mw" "$body_rows" "[c] Run check now  [k] Acknowledge all  [r] Refresh  [q] Back" out_lines
            ;;
        *)
            out_lines+=("${_UI_CYAN}Keyboard Shortcuts & Command Mode${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("  ${_UI_BOLD}Navigation${_UI_RST}")
            out_lines+=("  [1]..[6], [A]   Switch screens (Dashboard, Tasks, Focus, System, AI, Reports, Alerts)")
            out_lines+=("  [Tab]           Cycle screens        [q] / [Esc]  Back to Dashboard (quit from Dashboard)")
            out_lines+=("  [j]/[k], ↓/↑    Move selection       [g] / [G]    First / last task")
            out_lines+=("  ${_UI_BOLD}Tasks${_UI_RST}")
            out_lines+=("  [x] / [Enter]   Complete or reopen   [i]          Mark in progress")
            out_lines+=("  [a] [e] [d]     Add, edit, delete (asks for confirmation)")
            out_lines+=("  [v] / [/]       All vs active tasks / search (Tasks screen)")
            out_lines+=("  ${_UI_BOLD}Focus${_UI_RST}")
            out_lines+=("  [Space] / [f]   Start / pause / resume the focus timer   [S] Stop & save")
            out_lines+=("  [+] / [-]       Change next session length   [t] Choose task (Focus screen)")
            out_lines+=("  ${_UI_BOLD}Command mode [:]${_UI_RST}")
            out_lines+=("  :task add <title> | :task done|start|reopen|delete <id> | :focus start [min] | :focus stop")
            out_lines+=("  :tasks :focus :system :ai :reports :alerts :help :refresh :q")
            out_lines+=("  ${_UI_BOLD}Other${_UI_RST}")
            out_lines+=("  [r] Refresh   [Q] / [Ctrl+C] Quit (a running focus session keeps going in the background)")
            _tg_ui_subscreen_footer "$mw" "$body_rows" "Press [Esc] or [q] to return to the Dashboard." out_lines
            ;;
    esac
}

# ---------------------------------------------------------------------------
# Full-window frame renderer
# ---------------------------------------------------------------------------

_tg_ui_render_screen() {
    local active_view="$1"
    local selected_idx="$2"
    local status_msg="${3:-}"
    local show_all="${4:-false}"
    local search_q="${5:-}"

    local rows cols
    _tg_ui_get_terminal_size rows cols

    # Header (3 lines) + Footer & Status (4 lines) = 7 lines; body fills rows - 7
    local body_rows=$(( rows - 7 ))
    (( body_rows < 15 )) && body_rows=15

    local sw=21
    local mw=$(( cols - sw - 7 ))
    local half_l=$(( (mw - 3) / 2 ))
    local half_r=$(( mw - 3 - half_l ))

    local now_str db_badge
    now_str="$(date '+%a, %b %d, %Y %H:%M:%S')"
    if [[ "$_DB_ONLINE" == "true" ]]; then
        if [[ "${_DB_ACTIVE_BACKEND:-postgres}" == "sqlite" ]]; then
            db_badge="${_UI_CYAN}● SQLite${_UI_RST}"
        else
            db_badge="${_UI_GREEN}● Online${_UI_RST}"
        fi
    else
        db_badge="${_UI_YELLOW}● Offline${_UI_RST}"
    fi

    local hdr_left="${_UI_GREEN}[TG] Terminal Guardian${_UI_RST} ${_UI_BORDER}|${_UI_RST} ${_UI_DIM}Your Productivity Companion${_UI_RST}"
    local hdr_right="${_UI_DIM}${now_str}${_UI_RST}  ${db_badge}"
    local hdr_plain_l hdr_plain_r hdr_gap
    hdr_plain_l="$(_tg_ui_strip_ansi "$hdr_left")"
    hdr_plain_r="$(_tg_ui_strip_ansi "$hdr_right")"
    hdr_gap=$(( cols - 4 - ${#hdr_plain_l} - ${#hdr_plain_r} ))
    if (( hdr_gap < 1 )); then
        hdr_left="${_UI_GREEN}[TG] Terminal Guardian${_UI_RST}"
        hdr_plain_l="$(_tg_ui_strip_ansi "$hdr_left")"
        hdr_gap=$(( cols - 4 - ${#hdr_plain_l} - ${#hdr_plain_r} ))
        (( hdr_gap < 1 )) && hdr_gap=1
    fi

    printf '%s┌%s┐%s\033[K\n' "$_UI_BORDER" "$(_tg_ui_repeat_char "─" "$((cols - 2))")" "$_UI_RST"
    printf '%s│%s %s%*s%s %s│%s\033[K\n' \
        "$_UI_BORDER" "$_UI_RST" "$hdr_left" "$hdr_gap" "" "$hdr_right" "$_UI_BORDER" "$_UI_RST"
    printf '%s├%s┬%s┤%s\033[K\n' \
        "$_UI_BORDER" "$(_tg_ui_repeat_char "─" "$((sw + 2))")" "$(_tg_ui_repeat_char "─" "$((mw + 2))")" "$_UI_RST"

    local -a side_lines=()
    _tg_ui_build_sidebar_lines "$active_view" "$sw" "$body_rows" side_lines

    local -a main_lines=()
    if [[ "$active_view" == "1" ]]; then
        # Divide body_rows cleanly across Top (Tasks/System), Middle (Focus/AI = 5), Bottom (Activity)
        local mid_rows=5
        local rem_rows=$(( body_rows - mid_rows - 2 ))
        local act_rows=$(( rem_rows / 3 ))
        (( act_rows < 4 )) && act_rows=4
        local top_rows=$(( rem_rows - act_rows ))
        (( top_rows < 8 )) && top_rows=8

        local -a t_lines=() s_lines=() f_lines=() a_lines=() act_lines=()
        _tg_ui_build_tasks_panel "$half_l" "$top_rows" "$selected_idx" t_lines
        _tg_ui_build_system_panel "$half_r" "$top_rows" s_lines
        _tg_ui_build_focus_panel "$half_l" f_lines
        _tg_ui_build_ai_panel "$half_r" a_lines
        _tg_ui_build_activity_panel "$mw" "$act_rows" act_lines

        local i
        for (( i = 0; i < top_rows; i++ )); do
            main_lines+=("$(_tg_ui_pad_visible "${t_lines[i]:-}" "$half_l") ${_UI_BORDER}│${_UI_RST} $(_tg_ui_pad_visible "${s_lines[i]:-}" "$half_r")")
        done
        main_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$half_l")─┼─$(_tg_ui_repeat_char "─" "$half_r")${_UI_RST}")

        for (( i = 0; i < mid_rows; i++ )); do
            main_lines+=("$(_tg_ui_pad_visible "${f_lines[i]:-}" "$half_l") ${_UI_BORDER}│${_UI_RST} $(_tg_ui_pad_visible "${a_lines[i]:-}" "$half_r")")
        done
        main_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")

        for (( i = 0; i < act_rows; i++ )); do
            main_lines+=("${act_lines[i]:-}")
        done
    else
        _tg_ui_render_subscreen "$active_view" "$mw" "$body_rows" "$selected_idx" "$show_all" "$search_q" main_lines
    fi

    local r
    for (( r = 0; r < body_rows; r++ )); do
        _tg_ui_render_box_line "${side_lines[r]:-}" "${main_lines[r]:-}" "$sw" "$mw"
    done

    printf '%s├%s┴%s┤%s\033[K\n' \
        "$_UI_BORDER" "$(_tg_ui_repeat_char "─" "$((sw + 2))")" "$(_tg_ui_repeat_char "─" "$((mw + 2))")" "$_UI_RST"

    local footer_left="${_UI_DIM}[1] Dashboard  [2] Tasks  [3] Focus  [4] System  [5] AI  [6] Reports  [A] Alerts  [Tab] Next  [:] Cmd  [?] Help  [Q] Quit${_UI_RST}"
    local footer_right="${_UI_GREEN_SOFT}> Terminal Guardian v${TG_VERSION}${_UI_RST}"
    local fp_l fp_r f_gap
    fp_l="$(_tg_ui_strip_ansi "$footer_left")"
    fp_r="$(_tg_ui_strip_ansi "$footer_right")"
    f_gap=$(( cols - 4 - ${#fp_l} - ${#fp_r} ))
    if (( f_gap < 1 )); then
        footer_left="${_UI_DIM}[1] Dash [2] Tasks [3] Focus [4] Sys [5] AI [6] Rep [A] Alerts [:] Cmd [?] Help [Q] Quit${_UI_RST}"
        fp_l="$(_tg_ui_strip_ansi "$footer_left")"
        f_gap=$(( cols - 4 - ${#fp_l} - ${#fp_r} ))
    fi
    if (( f_gap < 1 )); then
        footer_left="${_UI_DIM}[1]Dash [2]Task [3]Foc [4]Sys [5]AI [6]Rep [A]Alrt [:]Cmd [?]Help [Q]Quit${_UI_RST}"
        footer_right="${_UI_GREEN_SOFT}> v${TG_VERSION}${_UI_RST}"
        fp_l="$(_tg_ui_strip_ansi "$footer_left")"
        fp_r="$(_tg_ui_strip_ansi "$footer_right")"
        f_gap=$(( cols - 4 - ${#fp_l} - ${#fp_r} ))
        (( f_gap < 1 )) && f_gap=1
    fi
    printf '%s│%s %s%*s%s %s│%s\033[K\n' \
        "$_UI_BORDER" "$_UI_RST" "$footer_left" "$f_gap" "" "$footer_right" "$_UI_BORDER" "$_UI_RST"
    printf '%s└%s┘%s\033[K\n' "$_UI_BORDER" "$(_tg_ui_repeat_char "─" "$((cols - 2))")" "$_UI_RST"

    if [[ "${_DB_ACTIVE_BACKEND:-postgres}" == "sqlite" ]]; then
        printf 'Config: %s | Database: SQLite (%s)' \
            "$TG_CONFIG_FILE" "$(tg_sqlite_path)"
    else
        printf 'Config: %s | Database: %s@%s:%s/%s' \
            "$TG_CONFIG_FILE" "$TG_DB_USER" "$TG_DB_HOST" "$TG_DB_PORT" "$TG_DB_NAME"
    fi
    if [[ -n "$status_msg" ]]; then
        printf ' | %s%s%s' "$_UI_GREEN" "$status_msg" "$_UI_RST"
    fi
    printf '\033[K'
    if [[ ! -t 1 ]]; then
        printf '\n'
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Interactive actions & command mode
# ---------------------------------------------------------------------------

_UI_STTY_SAVED=""

# Read a line from the user on the status line with echo and cursor restored.
#   _tg_ui_prompt <var_name> <label>
_tg_ui_prompt() {
    local -n _reply=$1
    local label="$2"
    _reply=""
    tput cnorm 2>/dev/null || true
    [[ -n "$_UI_STTY_SAVED" ]] && stty "$_UI_STTY_SAVED" 2>/dev/null
    printf '\r\033[K'
    IFS= read -r -e -p "$label" _reply || _reply=""
    stty -echo 2>/dev/null || true
    tput civis 2>/dev/null || true
}

_tg_ui_ensure_task_modules() {
    if declare -F tg_load_module >/dev/null 2>&1; then
        tg_load_module "productivity/categories.sh"
        tg_load_module "productivity/tasks.sh"
    fi
}

# Run a module command, putting its output (or cleaned error) in the status line.
_tg_ui_run_action() {
    local out rc=0
    out="$("$@" 2>&1)" || rc=$?
    out="${out%%$'\n'*}"
    if (( rc == 0 )); then
        _UI_STATUS_MSG="$out"
    else
        _UI_STATUS_MSG="Error: $(_tg_ui_clean_err "$out")"
    fi
    _tg_ui_cache_clear
    return "$rc"
}

_tg_ui_selected_task_field() {
    local idx="$1"
    local -n _id=$2 _title=$3 _status=$4
    if [[ "$_DB_ONLINE" != "true" ]] || (( idx < 0 || idx >= ${#_UI_TASK_ROWS[@]} )); then
        _UI_STATUS_MSG="No task selected."
        return 1
    fi
    local _p _d _c
    IFS=$'\x1f' read -r _id _title _p _status _d _c <<< "${_UI_TASK_ROWS[idx]}"
}

_tg_ui_toggle_selected_task() {
    local id title status
    _tg_ui_selected_task_field "$1" id title status || return 1
    _tg_ui_ensure_task_modules
    if [[ "$status" == "completed" ]]; then
        _tg_ui_run_action tg_task_reopen "$id"
    else
        _tg_ui_run_action tg_task_complete "$id"
    fi
}

_tg_ui_start_selected_task() {
    local id title status
    _tg_ui_selected_task_field "$1" id title status || return 1
    _tg_ui_ensure_task_modules
    _tg_ui_run_action tg_task_start "$id"
}

_tg_ui_quick_add_task() {
    if [[ "$_DB_ONLINE" != "true" ]]; then
        _UI_STATUS_MSG="Database offline; cannot add task."
        return 1
    fi

    local title priority category deadline estimate
    _tg_ui_prompt title "New task title (blank cancels): "
    if [[ -z "${title//[[:space:]]/}" ]]; then
        _UI_STATUS_MSG="Cancelled."
        return 0
    fi
    _tg_ui_prompt priority "Priority [low|medium|high|critical] (medium): "
    [[ -z "${priority//[[:space:]]/}" ]] && priority="medium"
    _tg_ui_prompt category "Category (optional): "
    _tg_ui_prompt deadline "Deadline (YYYY-MM-DD, 'today 17:00', 'tomorrow', '+2d'; optional): "
    _tg_ui_prompt estimate "Estimated minutes (optional): "

    _tg_ui_ensure_task_modules
    local -a args=( "$title" --priority "$(tg_trim "$priority")" )
    [[ -n "${category//[[:space:]]/}" ]] && args+=( --category "$category" )
    [[ -n "${deadline//[[:space:]]/}" ]] && args+=( --deadline "$(tg_trim "$deadline")" )
    [[ -n "${estimate//[[:space:]]/}" ]] && args+=( --estimate "$(tg_trim "$estimate")" )

    _tg_ui_run_action tg_task_add "${args[@]}" </dev/null
}

_tg_ui_edit_selected_task() {
    local id title status
    _tg_ui_selected_task_field "$1" id title status || return 1
    local priority
    IFS=$'\x1f' read -r _ _ priority _ _ _ <<< "${_UI_TASK_ROWS[$1]}"

    local new_title new_prio new_status new_deadline
    _tg_ui_prompt new_title "Edit #$id title [${title}] (Enter keeps): "
    _tg_ui_prompt new_prio "Priority [${priority}] (low|medium|high|critical): "
    _tg_ui_prompt new_status "Status [${status}] (pending|in_progress|completed|cancelled): "
    _tg_ui_prompt new_deadline "Deadline (blank keeps, 'none' clears, e.g. 'tomorrow 17:00'): "

    local -a args=( "$id" )
    [[ -n "${new_title//[[:space:]]/}" ]] && args+=( --title "$new_title" )
    [[ -n "${new_prio//[[:space:]]/}" ]] && args+=( --priority "$(tg_trim "$new_prio")" )
    [[ -n "${new_status//[[:space:]]/}" ]] && args+=( --status "$(tg_trim "$new_status")" )
    [[ -n "${new_deadline//[[:space:]]/}" ]] && args+=( --deadline "$(tg_trim "$new_deadline")" )

    if (( ${#args[@]} == 1 )); then
        _UI_STATUS_MSG="No changes made."
        return 0
    fi

    _tg_ui_ensure_task_modules
    _tg_ui_run_action tg_task_update "${args[@]}"
}

_tg_ui_delete_selected_task() {
    local id title status
    _tg_ui_selected_task_field "$1" id title status || return 1

    local confirm
    _tg_ui_prompt confirm "Delete task #$id '$title'? [y/N]: "
    if [[ ! "$confirm" =~ ^[Yy]([Ee][Ss])?$ ]]; then
        _UI_STATUS_MSG="Delete cancelled."
        return 0
    fi

    _tg_ui_ensure_task_modules
    _tg_ui_run_action tg_task_delete "$id" --yes
}

_tg_ui_load_ai_modules() {
    if declare -F tg_load_module >/dev/null 2>&1; then
        tg_load_module "monitor/cpu.sh"
        tg_load_module "monitor/memory.sh"
        tg_load_module "monitor/disk.sh"
        tg_load_module "monitor/processes.sh"
        tg_load_module "ai/ollama.sh"
        tg_load_module "ai/context.sh"
        tg_load_module "ai/prompts.sh"
    fi
    declare -F tg_ollama_ask_quiet >/dev/null 2>&1
}

# Ask the local model; mode "ask" prompts for a question, "plan" plans the day.
_tg_ui_prompt_ai() {
    local mode="${1:-ask}"
    if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        _UI_STATUS_MSG="curl and jq are required for AI prompts."
        return 1
    fi
    if ! _tg_ui_load_ai_modules; then
        _UI_STATUS_MSG="AI modules unavailable."
        return 1
    fi
    local err
    if ! err="$(tg_ollama_check_host 2>&1)"; then
        _UI_STATUS_MSG="$(_tg_ui_clean_err "$err")"
        return 1
    fi
    if ! tg_ollama_is_available || ! tg_ollama_pick_model 2>/dev/null; then
        _UI_STATUS_MSG="Ollama unavailable or no model installed (ollama serve; ollama pull llama3.2)."
        return 1
    fi

    local user_prompt context
    context="$(tg_ai_build_context 2>/dev/null || true)"
    if [[ "$mode" == "plan" ]]; then
        user_prompt="$(tg_ai_prompt_plan "$context")"
    else
        local question
        _tg_ui_prompt question "Ask AI ($TG_AI_MODEL): "
        [[ -z "${question//[[:space:]]/}" ]] && { _UI_STATUS_MSG="Cancelled."; return 0; }
        user_prompt="$context"$'\n\n'"Question: $question"
    fi

    printf '\r\033[K%sThinking with %s...%s' "$_UI_DIM" "$TG_AI_MODEL" "$_UI_RST"
    local reply
    reply="$(tg_ollama_ask_quiet "$(tg_ai_prompt_system_guard)" "$user_prompt" "${TG_OLLAMA_TIMEOUT:-120}")"
    if [[ -n "$reply" ]]; then
        _UI_AI_LAST_REPLY="$reply"
        _UI_STATUS_MSG="AI replied."
    else
        _UI_STATUS_MSG="No reply from Ollama at ${TG_OLLAMA_HOST}."
    fi
}

_tg_ui_run_command_mode() {
    local -n view_ref=$1
    local -n quit_ref=$2

    local cmd_line
    _tg_ui_prompt cmd_line ":"
    cmd_line="$(tg_trim "$cmd_line")"
    [[ -z "$cmd_line" ]] && return 0

    local cmd arg1 rest
    read -r cmd arg1 rest <<< "$cmd_line"

    case "$cmd" in
        q|quit|exit)
            quit_ref="true"
            ;;
        dashboard|dash|home) view_ref="1" ;;
        tasks)          view_ref="2" ;;
        focus)
            case "${arg1:-}" in
                start)
                    if [[ "$rest" =~ ^[1-9][0-9]*$ ]] && (( rest <= 600 )); then
                        _FOCUS_PLANNED_MIN="$rest"
                    fi
                    _tg_ui_focus_sync
                    [[ "$_FOCUS_STATE" == "idle" ]] && _tg_ui_focus_start_or_toggle
                    view_ref="3"
                    ;;
                pause|resume)
                    _tg_ui_focus_sync
                    if [[ ( "$arg1" == "pause" && "$_FOCUS_STATE" == "running" ) || ( "$arg1" == "resume" && "$_FOCUS_STATE" == "paused" ) ]]; then
                        _tg_ui_focus_start_or_toggle
                    else
                        _UI_STATUS_MSG="Focus timer is ${_FOCUS_STATE}."
                    fi
                    ;;
                stop)
                    _tg_ui_focus_stop
                    ;;
                *)
                    view_ref="3"
                    ;;
            esac
            ;;
        system|sys)     view_ref="4" ;;
        ai)             view_ref="5" ;;
        reports|report) view_ref="6" ;;
        alerts)         view_ref="A" ;;
        help)           view_ref="?" ;;
        refresh)        _tg_ui_cache_clear; _UI_STATUS_MSG="Refreshed." ;;
        task)
            _tg_ui_ensure_task_modules
            local arg_rest="$rest"
            case "${arg1:-}" in
                add)
                    if [[ -z "${arg_rest//[[:space:]]/}" ]]; then
                        _UI_STATUS_MSG="Usage: :task add <title>"
                    else
                        _tg_ui_run_action tg_task_add "$arg_rest" </dev/null || true
                    fi
                    ;;
                complete|done) _tg_ui_run_action tg_task_complete "$arg_rest" || true ;;
                start)         _tg_ui_run_action tg_task_start "$arg_rest" || true ;;
                reopen)        _tg_ui_run_action tg_task_reopen "$arg_rest" || true ;;
                delete|rm)
                    if [[ ! "$arg_rest" =~ ^[1-9][0-9]*$ ]]; then
                        _UI_STATUS_MSG="Usage: :task delete <id>"
                    else
                        local confirm
                        _tg_ui_prompt confirm "Delete task #${arg_rest}? [y/N]: "
                        if [[ "$confirm" =~ ^[Yy]([Ee][Ss])?$ ]]; then
                            _tg_ui_run_action tg_task_delete "$arg_rest" --yes || true
                        else
                            _UI_STATUS_MSG="Delete cancelled."
                        fi
                    fi
                    ;;
                *) _UI_STATUS_MSG="Usage: :task add <title> | done|start|reopen|delete <id>" ;;
            esac
            ;;
        *)
            _UI_STATUS_MSG="Unknown command: :${cmd} (try :tasks, :focus start 25, :task add <title>, :help, :q)"
            ;;
    esac
}

_tg_ui_read_key() {
    local -n out_key=$1
    local ch seq
    if ! IFS= read -rsn1 -t 1 ch; then
        out_key="TICK"
        return 0
    fi
    if [[ "$ch" == $'\033' ]]; then
        if IFS= read -rsn2 -t 0.05 seq; then
            case "$seq" in
                "[A") out_key="UP" ;;
                "[B") out_key="DOWN" ;;
                "[C") out_key="RIGHT" ;;
                "[D") out_key="LEFT" ;;
                "[Z") out_key="BTAB" ;;
                *)    out_key="ESC" ;;
            esac
        else
            out_key="ESC"
        fi
    elif [[ "$ch" == $'\t' ]]; then
        out_key="TAB"
    else
        out_key="$ch"
    fi
}

# Reload task/activity data with the limits and filters appropriate for a view.
_tg_ui_refresh_data() {
    local view="$1" show_all="$2" search_q="$3"
    if [[ "$view" == "2" ]]; then
        _tg_ui_collect_db_data 200 "$show_all" "$search_q"
    else
        _tg_ui_collect_db_data 10 "false" ""
    fi
}

tg_ui_dashboard() {
    local once="false"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: tg dashboard [--once]

Options:
  --once    Render the dashboard once and exit without interactive loop
EOF
                return "$TG_EXIT_OK"
                ;;
            --once|--static)
                once="true"
                shift
                ;;
            *)
                tg_log_error "Unknown option for dashboard: $1"
                return "$TG_EXIT_USAGE"
                ;;
        esac
    done

    _tg_ui_init_colors
    _tg_ui_collect_system_metrics
    _tg_ui_collect_db_data 8 "false" ""
    _tg_ui_focus_init

    if [[ "$once" == "true" || ! -t 0 || ! -t 1 ]]; then
        _tg_ui_render_screen "1" "0" "" "false" ""
        if [[ -t 1 ]]; then
            printf '\n'
        fi
        return "$TG_EXIT_OK"
    fi

    local active_view="1"
    local selected_idx=0
    local _UI_STATUS_MSG=""
    local show_all_tasks="false"
    local search_query=""
    local _UI_AI_LAST_REPLY=""
    local tick_counter=0 backend_ticks=0
    local quit_requested="false"
    local key=""
    local -a view_cycle=(1 2 3 4 5 6 A)

    # The dashboard runs without errexit: a failing query must never kill the TUI.
    set +e
    _UI_STTY_SAVED="$(stty -g 2>/dev/null || true)"

    _tg_ui_cleanup() {
        [[ -n "$_UI_STTY_SAVED" ]] && stty "$_UI_STTY_SAVED" 2>/dev/null
        tput cnorm 2>/dev/null || true
        tput rmcup 2>/dev/null || true
    }
    trap '_tg_ui_cleanup' EXIT
    trap 'quit_requested="true"' INT TERM HUP
    trap 'tick_counter=5' WINCH

    tput smcup 2>/dev/null || true
    tput civis 2>/dev/null || true
    stty -echo 2>/dev/null || true
    printf '\033[2J'

    while [[ "$quit_requested" != "true" ]]; do
        # Keep the selection within the loaded rows.
        if (( selected_idx >= ${#_UI_TASK_ROWS[@]} )); then
            selected_idx=$(( ${#_UI_TASK_ROWS[@]} - 1 ))
        fi
        (( selected_idx < 0 )) && selected_idx=0

        printf '\033[H'
        _tg_ui_render_screen "$active_view" "$selected_idx" "$_UI_STATUS_MSG" "$show_all_tasks" "$search_query"
        printf '\033[J'

        _tg_ui_read_key key
        [[ "$quit_requested" == "true" ]] && break
        [[ "$key" != "TICK" ]] && _UI_STATUS_MSG=""

        _tg_ui_focus_tick

        case "$key" in
            TICK)
                _tg_ui_collect_system_metrics
                tick_counter=$(( tick_counter + 1 ))
                backend_ticks=$(( backend_ticks + 1 ))
                if (( tick_counter >= 5 )); then
                    tick_counter=0
                    # Re-detect PostgreSQL vs SQLite every ~30s so auto mode can switch.
                    if (( backend_ticks >= 30 )); then
                        backend_ticks=0
                        tg_db_reset_backend_cache
                    fi
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                continue
                ;;
            Q)
                quit_requested="true"
                ;;
            q|ESC)
                if [[ "$active_view" != "1" ]]; then
                    active_view="1"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                elif [[ "$key" == "q" ]]; then
                    quit_requested="true"
                fi
                ;;
            1|3|4|5|6|A|'?')
                active_view="$key"
                [[ "$key" == "1" ]] && _tg_ui_refresh_data "1" "false" ""
                ;;
            2)
                active_view="2"
                _tg_ui_refresh_data "2" "$show_all_tasks" "$search_query"
                selected_idx=0
                ;;
            TAB|BTAB)
                local vi=0 n=${#view_cycle[@]} i
                for (( i = 0; i < n; i++ )); do
                    [[ "${view_cycle[i]}" == "$active_view" ]] && vi=$i
                done
                if [[ "$key" == "TAB" ]]; then
                    vi=$(( (vi + 1) % n ))
                else
                    vi=$(( (vi + n - 1) % n ))
                fi
                active_view="${view_cycle[vi]}"
                _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                selected_idx=0
                ;;
            j|DOWN)
                if (( ${#_UI_TASK_ROWS[@]} > 0 && selected_idx < ${#_UI_TASK_ROWS[@]} - 1 )); then
                    selected_idx=$(( selected_idx + 1 ))
                fi
                ;;
            k|UP)
                if [[ "$active_view" == "A" && "$key" == "k" ]]; then
                    if declare -F tg_load_module >/dev/null 2>&1; then
                        tg_load_module "alerts/rules.sh"
                        tg_load_module "alerts/checker.sh"
                        _tg_ui_run_action tg_alerts_ack all
                    fi
                elif (( selected_idx > 0 )); then
                    selected_idx=$(( selected_idx - 1 ))
                fi
                ;;
            g) selected_idx=0 ;;
            G) selected_idx=$(( ${#_UI_TASK_ROWS[@]} - 1 )) ;;
            x|X|"")
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_toggle_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            i)
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_start_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            a)
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_quick_add_task
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            e)
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_edit_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            d)
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_delete_selected_task "$selected_idx"
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            v)
                if [[ "$active_view" == "2" ]]; then
                    if [[ "$show_all_tasks" == "true" ]]; then
                        show_all_tasks="false"
                        _UI_STATUS_MSG="Showing active & today's tasks."
                    else
                        show_all_tasks="true"
                        _UI_STATUS_MSG="Showing all tasks."
                    fi
                    _tg_ui_refresh_data "2" "$show_all_tasks" "$search_query"
                    selected_idx=0
                fi
                ;;
            /)
                if [[ "$active_view" == "2" ]]; then
                    _tg_ui_prompt search_query "Search tasks (blank clears): "
                    search_query="$(tg_trim "$search_query")"
                    _tg_ui_refresh_data "2" "$show_all_tasks" "$search_query"
                    selected_idx=0
                fi
                ;;
            " "|f)
                if [[ "$active_view" == "1" || "$active_view" == "3" ]]; then
                    _tg_ui_focus_start_or_toggle
                fi
                ;;
            S|s)
                if [[ "$active_view" == "1" || "$active_view" == "3" ]]; then
                    _tg_ui_focus_stop
                    _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                fi
                ;;
            +|=)
                if [[ "$active_view" == "3" ]] && (( _FOCUS_PLANNED_MIN < 180 )); then
                    _FOCUS_PLANNED_MIN=$(( _FOCUS_PLANNED_MIN + 5 ))
                    _tg_ui_focus_sync
                    _UI_STATUS_MSG="Next focus session: ${_FOCUS_PLANNED_MIN}m."
                fi
                ;;
            -|_)
                if [[ "$active_view" == "3" ]] && (( _FOCUS_PLANNED_MIN > 5 )); then
                    _FOCUS_PLANNED_MIN=$(( _FOCUS_PLANNED_MIN - 5 ))
                    _tg_ui_focus_sync
                    _UI_STATUS_MSG="Next focus session: ${_FOCUS_PLANNED_MIN}m."
                fi
                ;;
            t)
                if [[ "$active_view" == "3" && "$_DB_ONLINE" == "true" ]]; then
                    local tid ttitle=""
                    _tg_ui_prompt tid "Task ID to focus on (blank clears): "
                    tid="$(tg_trim "$tid")"
                    if [[ -z "$tid" ]]; then
                        _FOCUS_TASK_ID=""
                        _FOCUS_TASK_TITLE=""
                        _UI_STATUS_MSG="Cleared focus task."
                    elif [[ "$tid" =~ ^[1-9][0-9]*$ ]]; then
                        if [[ "${_DB_ACTIVE_BACKEND:-postgres}" == "sqlite" ]]; then
                            ttitle="$(_tg_ui_quiet_sqlite "SELECT title FROM tasks WHERE id = ${tid} LIMIT 1;" -noheader)"
                        else
                            ttitle="$(_tg_ui_quiet_psql -t -A -v tid="$tid" -f - <<< "SELECT title FROM tasks WHERE id = :'tid'::BIGINT LIMIT 1;")"
                        fi
                        if [[ -n "$ttitle" ]]; then
                            _FOCUS_TASK_ID="$tid"
                            _FOCUS_TASK_TITLE="$ttitle"
                            _UI_STATUS_MSG="Focus target: #${tid} ${ttitle}"
                            [[ "$_FOCUS_STATE" != "idle" ]] && _UI_STATUS_MSG+=" (applies to the next session)"
                        else
                            _UI_STATUS_MSG="Task #${tid} not found."
                        fi
                    else
                        _UI_STATUS_MSG="Invalid task ID."
                    fi
                fi
                ;;
            p|P)
                if [[ "$active_view" == "5" ]]; then
                    if [[ "$key" == "P" ]]; then
                        _tg_ui_prompt_ai plan
                    else
                        _tg_ui_prompt_ai ask
                    fi
                fi
                ;;
            c)
                if [[ "$active_view" == "5" ]]; then
                    _UI_AI_LAST_REPLY=""
                elif [[ "$active_view" == "A" ]] && declare -F tg_load_module >/dev/null 2>&1; then
                    tg_load_module "monitor/cpu.sh"; tg_load_module "monitor/memory.sh"
                    tg_load_module "monitor/disk.sh"; tg_load_module "monitor/processes.sh"
                    tg_load_module "alerts/rules.sh"; tg_load_module "productivity/reminders.sh"
                    tg_load_module "alerts/checker.sh"
                    printf '\r\033[KRunning alert check...'
                    local check_out
                    check_out="$(tg_alerts_check 2>&1)"
                    _UI_STATUS_MSG="${check_out##*$'\n'}"
                    _tg_ui_cache_clear
                fi
                ;;
            :)
                _tg_ui_run_command_mode active_view quit_requested
                _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                ;;
            r|R)
                _tg_ui_collect_system_metrics
                tg_db_reset_backend_cache
                _tg_ui_cache_clear
                _tg_ui_refresh_data "$active_view" "$show_all_tasks" "$search_query"
                _UI_STATUS_MSG="Refreshed."
                ;;
            *)
                ;;
        esac

        if [[ "$quit_requested" == "true" && "$_FOCUS_STATE" == "running" && "$key" != "TICK" ]]; then
            local answer
            _tg_ui_prompt answer "Focus session is running and will keep tracking in the background. Quit? [y/N]: "
            if [[ ! "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
                quit_requested="false"
                _UI_STATUS_MSG="Staying in Terminal Guardian."
            fi
        fi
    done

    _tg_ui_cleanup
    trap - EXIT INT TERM HUP WINCH
    if [[ "$_FOCUS_STATE" != "idle" ]]; then
        printf "Focus session still %s (%s left). Use 'tg focus status' or 'tg focus stop'.\n" \
            "$_FOCUS_STATE" "$(_tg_ui_focus_format_mmss "$_FOCUS_REMAINING_SEC")"
    fi
    return 0
}
