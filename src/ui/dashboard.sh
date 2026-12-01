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

    if [[ "${TG_CONFIG_OVERRIDE_ACTIVE:-false}" != "true" ]] && declare -F tg_db_load_env >/dev/null 2>&1; then
        tg_db_load_env
    fi

    local -a conn_args=()
    if [[ -n "${TG_DATABASE_URL:-}" ]]; then
        conn_args+=("$TG_DATABASE_URL")
    else
        conn_args+=(
            -h "${TG_DB_HOST:-localhost}"
            -p "${TG_DB_PORT:-5432}"
            -U "${TG_DB_USER:-postgres}"
            -d "${TG_DB_NAME:-terminal_guardian}"
        )
    fi

    if [[ -n "${TG_DB_PASSWORD:-}" ]]; then
        PGPASSWORD="$TG_DB_PASSWORD" PGCONNECT_TIMEOUT=2 \
            psql "${conn_args[@]}" -v ON_ERROR_STOP=1 -X -q "$@" 2>/dev/null
    else
        PGCONNECT_TIMEOUT=2 \
            psql "${conn_args[@]}" -v ON_ERROR_STOP=1 -X -q "$@" 2>/dev/null
    fi
}

_tg_ui_quiet_sqlite() {
    command -v sqlite3 >/dev/null 2>&1 || return 1
    tg_sqlite_init >/dev/null 2>&1 || return 1
    local db_path
    db_path="$(tg_sqlite_path)"
    local sql="$1"
    shift
    sqlite3 -bail "$@" "$db_path" <<< $'PRAGMA foreign_keys = ON;\n'"$sql" 2>/dev/null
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
    if declare -F tg_db_backend >/dev/null 2>&1; then
        backend="$(tg_db_backend 2>/dev/null || true)"
    fi
    if [[ -z "$backend" ]]; then
        return 0
    fi
    _DB_ACTIVE_BACKEND="$backend"

    if [[ "$backend" == "sqlite" ]]; then
        local q_search=""
        [[ -n "$search_query" ]] && q_search="$(tg_sqlite_quote "$search_query")"
        local show_filter="t.status IN ('pending', 'in_progress') OR (t.status = 'completed' AND date(t.completed_at) = date('now', 'localtime'))"
        [[ "$show_all_tasks" == "true" ]] && show_filter="1=1"
        local search_filter="1=1"
        [[ -n "$search_query" ]] && search_filter="(LOWER(t.title) LIKE '%' || LOWER(${q_search}) || '%' OR LOWER(COALESCE(t.description, '')) LIKE '%' || LOWER(${q_search}) || '%')"

        local combined
        if ! combined="$(
            _tg_ui_quiet_sqlite "
                SELECT 'COUNTS',
                    COALESCE(SUM(CASE WHEN status = 'completed' AND date(completed_at) = date('now', 'localtime') THEN 1 ELSE 0 END), 0),
                    COALESCE(SUM(CASE WHEN status IN ('pending', 'in_progress') OR (status = 'completed' AND date(completed_at) = date('now', 'localtime')) THEN 1 ELSE 0 END), 0),
                    '', '', '', ''
                FROM tasks;

                SELECT 'TOP', CAST(id AS TEXT), title, '', '', '', ''
                FROM tasks
                WHERE status IN ('pending', 'in_progress')
                ORDER BY
                    CASE priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
                    CASE WHEN deadline IS NULL THEN 1 ELSE 0 END ASC,
                    deadline ASC,
                    id ASC
                LIMIT 1;

                SELECT 'TASK', CAST(t.id AS TEXT), t.title, t.priority, t.status,
                    CASE
                        WHEN t.deadline IS NULL THEN '-'
                        WHEN date(t.deadline) = date('now', 'localtime') THEN 'Today'
                        WHEN datetime(t.deadline) < datetime('now') AND t.status IN ('pending', 'in_progress') THEN 'Overdue'
                        ELSE SUBSTR(t.deadline, 1, 10)
                    END,
                    COALESCE(c.name, '-')
                FROM tasks t
                LEFT JOIN categories c ON c.id = t.category_id
                WHERE (${show_filter}) AND (${search_filter})
                ORDER BY
                    CASE WHEN t.status = 'completed' THEN 1 WHEN t.status = 'cancelled' THEN 2 ELSE 0 END ASC,
                    CASE t.priority WHEN 'critical' THEN 1 WHEN 'high' THEN 2 WHEN 'medium' THEN 3 ELSE 4 END ASC,
                    CASE WHEN t.deadline IS NULL THEN 1 ELSE 0 END ASC,
                    t.deadline ASC,
                    t.id ASC
                LIMIT ${task_limit};

                SELECT 'ACT', ts_label, tag, summary, '', '', ''
                FROM (
                    SELECT completed_at AS ts, SUBSTR(completed_at, 12, 5) AS ts_label,
                           'Task' AS tag, 'Completed: ' || title AS summary
                    FROM tasks WHERE status = 'completed' AND completed_at IS NOT NULL
                    UNION ALL
                    SELECT created_at AS ts, SUBSTR(created_at, 12, 5) AS ts_label,
                           'Task' AS tag, 'Created: ' || title AS summary
                    FROM tasks
                    UNION ALL
                    SELECT started_at AS ts, SUBSTR(started_at, 12, 5) AS ts_label,
                           'Focus' AS tag, CAST(planned_minutes AS TEXT) || ' min session (' || status || ')' AS summary
                    FROM focus_sessions
                    UNION ALL
                    SELECT created_at AS ts, SUBSTR(created_at, 12, 5) AS ts_label,
                           'Alert' AS tag, message AS summary
                    FROM alert_events
                ) feed
                ORDER BY ts DESC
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
        WHEN t.deadline::date = CURRENT_DATE THEN 'Today'
        WHEN t.deadline < NOW() AND t.status IN ('pending', 'in_progress') THEN 'Overdue'
        ELSE TO_CHAR(t.deadline AT TIME ZONE 'UTC', 'Mon DD')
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

SELECT 'ACT', ts_label, tag, summary, '', '', ''
FROM (
    SELECT completed_at AS ts, TO_CHAR(completed_at, 'HH24:MI') AS ts_label,
           'Task' AS tag, 'Completed: ' || title AS summary
    FROM tasks WHERE status = 'completed' AND completed_at IS NOT NULL
    UNION ALL
    SELECT created_at AS ts, TO_CHAR(created_at, 'HH24:MI') AS ts_label,
           'Task' AS tag, 'Created: ' || title AS summary
    FROM tasks
    UNION ALL
    SELECT started_at AS ts, TO_CHAR(started_at, 'HH24:MI') AS ts_label,
           'Focus' AS tag, planned_minutes::TEXT || ' min session (' || status || ')' AS summary
    FROM focus_sessions
    UNION ALL
    SELECT created_at AS ts, TO_CHAR(created_at, 'HH24:MI') AS ts_label,
           'Alert' AS tag, message AS summary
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
# Focus timer state & PostgreSQL persistence
# ---------------------------------------------------------------------------

_tg_ui_focus_init() {
    _FOCUS_STATE="idle"
    _FOCUS_PLANNED_MIN="${TG_FOCUS_MINUTES:-50}"
    [[ ! "$_FOCUS_PLANNED_MIN" =~ ^[1-9][0-9]*$ ]] && _FOCUS_PLANNED_MIN=50
    _FOCUS_REMAINING_SEC=$(( _FOCUS_PLANNED_MIN * 60 ))
    _FOCUS_ELAPSED_SEC=0
    _FOCUS_TASK_ID=""
    _FOCUS_TASK_TITLE=""
    _FOCUS_DB_ID=""
    _FOCUS_LAST_EPOCH=0
}

_tg_ui_focus_format_mmss() {
    local secs="$1"
    (( secs < 0 )) && secs=0
    printf '%02d : %02d' "$(( secs / 60 ))" "$(( secs % 60 ))"
}

_tg_ui_focus_finish_db() {
    local final_status="$1"
    if [[ "$_DB_ONLINE" == "true" && -n "$_FOCUS_DB_ID" ]]; then
        if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
            _tg_ui_quiet_sqlite "
                UPDATE focus_sessions
                SET ended_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now'),
                    actual_seconds = ${_FOCUS_ELAPSED_SEC},
                    status = $(tg_sqlite_quote "$final_status")
                WHERE id = ${_FOCUS_DB_ID};
            " >/dev/null || true
        else
            _tg_ui_quiet_psql \
                -v session_id="$_FOCUS_DB_ID" \
                -v actual_sec="$_FOCUS_ELAPSED_SEC" \
                -v final_status="$final_status" \
                -f - >/dev/null <<'SQL' || true
UPDATE focus_sessions
SET ended_at = NOW(),
    actual_seconds = :'actual_sec'::INTEGER,
    status = :'final_status'
WHERE id = :'session_id'::BIGINT;
SQL
        fi
    fi
    _FOCUS_DB_ID=""
}

_tg_ui_focus_tick() {
    if [[ "$_FOCUS_STATE" != "running" ]]; then
        return 0
    fi
    local now_epoch delta
    printf -v now_epoch '%(%s)T' -1
    delta=$(( now_epoch - _FOCUS_LAST_EPOCH ))
    (( delta <= 0 )) && return 0

    _FOCUS_LAST_EPOCH="$now_epoch"
    _FOCUS_ELAPSED_SEC=$(( _FOCUS_ELAPSED_SEC + delta ))
    _FOCUS_REMAINING_SEC=$(( _FOCUS_REMAINING_SEC - delta ))

    if (( _FOCUS_REMAINING_SEC <= 0 )); then
        _FOCUS_REMAINING_SEC=0
        _FOCUS_STATE="idle"
        _tg_ui_focus_finish_db "completed"
        _FOCUS_REMAINING_SEC=$(( _FOCUS_PLANNED_MIN * 60 ))
        _FOCUS_ELAPSED_SEC=0
        if [[ "${TG_NOTIFICATION_ENABLED:-true}" == "true" ]] && command -v notify-send >/dev/null 2>&1; then
            notify-send "Terminal Guardian" "Focus session completed (${_FOCUS_PLANNED_MIN}m)!" 2>/dev/null || true
        fi
        _UI_STATUS_MSG="Focus session completed!"
    fi
}

_tg_ui_focus_start_or_toggle() {
    local now_epoch
    printf -v now_epoch '%(%s)T' -1

    case "$_FOCUS_STATE" in
        idle)
            if [[ -z "$_FOCUS_TASK_ID" && -n "$_UI_TOP_TASK_ID" ]]; then
                _FOCUS_TASK_ID="$_UI_TOP_TASK_ID"
                _FOCUS_TASK_TITLE="$_UI_TOP_TASK_TITLE"
            fi
            _FOCUS_REMAINING_SEC=$(( _FOCUS_PLANNED_MIN * 60 ))
            _FOCUS_ELAPSED_SEC=0
            _FOCUS_LAST_EPOCH="$now_epoch"
            _FOCUS_STATE="running"
            _FOCUS_DB_ID=""
            if [[ "$_DB_ONLINE" == "true" ]]; then
                if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
                    _FOCUS_DB_ID="$(
                        _tg_ui_quiet_sqlite "
                            INSERT INTO focus_sessions (task_id, planned_minutes, status)
                            VALUES (${_FOCUS_TASK_ID:-NULL}, ${_FOCUS_PLANNED_MIN}, 'running');
                            SELECT last_insert_rowid();
                        " -noheader || true
                    )"
                else
                    _FOCUS_DB_ID="$(
                        _tg_ui_quiet_psql -t -A \
                            -v task_id="$_FOCUS_TASK_ID" \
                            -v mins="$_FOCUS_PLANNED_MIN" \
                            -f - <<'SQL' || true
INSERT INTO focus_sessions (task_id, planned_minutes, status)
VALUES (NULLIF(:'task_id', '')::BIGINT, :'mins'::INTEGER, 'running')
RETURNING id;
SQL
                    )"
                fi
                _FOCUS_DB_ID="${_FOCUS_DB_ID//[[:space:]]/}"
            fi
            _UI_STATUS_MSG="Focus timer started (${_FOCUS_PLANNED_MIN}m)."
            ;;
        running)
            _FOCUS_STATE="paused"
            _UI_STATUS_MSG="Focus timer paused at $(_tg_ui_focus_format_mmss "$_FOCUS_REMAINING_SEC")."
            ;;
        paused)
            _FOCUS_LAST_EPOCH="$now_epoch"
            _FOCUS_STATE="running"
            _UI_STATUS_MSG="Focus timer resumed."
            ;;
    esac
}

_tg_ui_focus_stop() {
    if [[ "$_FOCUS_STATE" == "idle" ]]; then
        _UI_STATUS_MSG="No focus session running."
        return 0
    fi
    _tg_ui_focus_finish_db "interrupted"
    local mins_done=$(( _FOCUS_ELAPSED_SEC / 60 ))
    _FOCUS_STATE="idle"
    _FOCUS_REMAINING_SEC=$(( _FOCUS_PLANNED_MIN * 60 ))
    _FOCUS_ELAPSED_SEC=0
    _UI_STATUS_MSG="Stopped focus session (${mins_done}m logged)."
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
        out_lines+=("${_UI_YELLOW}$(_tg_ui_truncate "PostgreSQL offline (${TG_DB_HOST}:${TG_DB_PORT}/${TG_DB_NAME})" "$pw")${_UI_RST}")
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
        local idx=0 row id title priority status due_label _cat check_box styled_title badge due_col row_prefix pad_gap
        pad_gap="$(printf '%*s' "$gap_w" "")"
        for row in "${_UI_TASK_ROWS[@]}"; do
            (( idx >= list_slots )) && break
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

            out_lines+=("${row_prefix}${check_box} ${styled_title}${pad_gap}${badge}${pad_gap}${_UI_DIM}${due_col}${_UI_RST}")
            idx=$(( idx + 1 ))
        done
    fi

    while (( ${#out_lines[@]} < max_rows - 1 )); do
        out_lines+=("")
    done

    local task_hint="+ [a] Add  [e] Edit  [x] Done  [d] Del  [j/k]"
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
    local target_name="${_FOCUS_TASK_TITLE:-$_UI_TOP_TASK_TITLE}"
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
            btn_label="[ ▶ Start Focus (Space / f) ]"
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
    out_lines+=("${_UI_DIM}$(_tg_ui_truncate "  Press [5] for AI screen or ':' command mode" "$pw")${_UI_RST}")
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
        out_lines+=("${_UI_DIM}  Connect PostgreSQL to see task, focus, and alert activity.${_UI_RST}")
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
                local id_w=4 cat_w=12 prio_w=6 stat_w=11 due_w=9
                local title_w=$(( mw - id_w - cat_w - prio_w - stat_w - due_w - 10 ))
                (( title_w < 12 )) && title_w=12

                out_lines+=("${_UI_BOLD}  $(printf "%-${id_w}s %-${title_w}s %-${cat_w}s %-${prio_w}s %-${stat_w}s %-${due_w}s" \
                    "ID" "TITLE" "CATEGORY" "PRIO" "STATUS" "DUE")${_UI_RST}")

                local max_list=$(( body_rows - 5 ))
                (( max_list < 3 )) && max_list=3
                local idx=0 row id title priority status due_label cat_name prefix line_body
                for row in "${_UI_TASK_ROWS[@]}"; do
                    (( idx >= max_list )) && break
                    IFS=$'\x1f' read -r id title priority status due_label cat_name <<< "$row"
                    title="$(_tg_ui_truncate "$title" "$title_w")"
                    cat_name="$(_tg_ui_truncate "$cat_name" "$cat_w")"
                    due_label="$(_tg_ui_truncate "$due_label" "$due_w")"
                    if (( idx == selected_idx )); then
                        prefix="${_UI_GREEN}▸ ${_UI_RST}"
                    else
                        prefix="  "
                    fi
                    line_body="$(printf "%-${id_w}s %-${title_w}s %-${cat_w}s %-${prio_w}s %-${stat_w}s %-${due_w}s" \
                        "$id" "$title" "$cat_name" "$priority" "$status" "$due_label")"
                    if [[ "$status" == "completed" ]]; then
                        out_lines+=("${prefix}${_UI_DIM}${line_body}${_UI_RST}")
                    else
                        out_lines+=("${prefix}${line_body}")
                    fi
                    idx=$(( idx + 1 ))
                done
            fi

            while (( ${#out_lines[@]} < body_rows - 2 )); do
                out_lines+=("")
            done
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("${_UI_DIM}[j/k] Select  [x] Complete/Reopen  [a] Add  [e] Edit  [d] Delete  [v] All/Active  [/] Search  [1] Back${_UI_RST}")
            ;;
        3)
            out_lines+=("${_UI_CYAN}Focus Mode${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("  State           : ${_UI_WHITE}${_FOCUS_STATE^^}${_UI_RST}")
            out_lines+=("  Timer           : ${_UI_BOLD}${_UI_GREEN}$(_tg_ui_focus_format_mmss "$_FOCUS_REMAINING_SEC")${_UI_RST} (planned: ${_FOCUS_PLANNED_MIN} min)")
            out_lines+=("  Target Task     : ${_UI_WHITE}$(_tg_ui_truncate "${_FOCUS_TASK_TITLE:-$_UI_TOP_TASK_TITLE}" "$((mw - 20))")${_UI_RST}")
            out_lines+=("")
            out_lines+=("${_UI_CYAN}Recent Focus Sessions:${_UI_RST}")
            if [[ "$_DB_ONLINE" == "true" ]]; then
                local fs_out fline
                if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
                    fs_out="$(
                        _tg_ui_quiet_sqlite "
                            SELECT
                                f.id,
                                COALESCE(SUBSTR(t.title, 1, 32), '(no task)') AS task,
                                CAST(f.planned_minutes AS TEXT) || 'm' AS plan,
                                COALESCE(CAST(f.actual_seconds / 60 AS TEXT) || 'm', '-') AS actual,
                                f.status,
                                SUBSTR(REPLACE(f.started_at, 'T', ' '), 1, 16) AS started
                            FROM focus_sessions f
                            LEFT JOIN tasks t ON t.id = f.task_id
                            ORDER BY f.started_at DESC
                            LIMIT 8;
                        " -header -column || true
                    )"
                else
                    fs_out="$(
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
                    )" || true
                fi
                if [[ -n "$fs_out" ]]; then
                    while IFS= read -r fline; do
                        out_lines+=("  $(_tg_ui_truncate "$fline" "$((mw - 2))")")
                    done <<< "$fs_out"
                else
                    out_lines+=("  ${_UI_DIM}No focus sessions recorded yet.${_UI_RST}")
                fi
            else
                out_lines+=("  ${_UI_YELLOW}Database offline.${_UI_RST}")
            fi
            while (( ${#out_lines[@]} < body_rows - 2 )); do
                out_lines+=("")
            done
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("${_UI_DIM}[Space/s] Start/Pause/Resume  [S] Stop & Save  [+/-] +/-5 min  [t] Pick task  [1] Back${_UI_RST}")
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
            local ps_out pline
            ps_out="$(ps -eo pid,user,comm,%cpu,%mem,etime --sort=-%cpu 2>/dev/null | head -n "$ps_limit")" || true
            while IFS= read -r pline; do
                out_lines+=("  $(_tg_ui_truncate "$pline" "$((mw - 2))")")
            done <<< "$ps_out"
            while (( ${#out_lines[@]} < body_rows - 2 )); do
                out_lines+=("")
            done
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("${_UI_DIM}[r] Refresh now  [1] Dashboard  [Q] Quit${_UI_RST}")
            ;;
        5)
            out_lines+=("${_UI_CYAN}Local AI Assistant (Ollama)${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            local ollama_url="${TG_OLLAMA_HOST:-http://127.0.0.1:11434}"
            local ollama_status="Offline (start 'ollama serve' locally to enable)"
            local models_list=""
            if command -v curl >/dev/null 2>&1 && curl -sf --max-time 1 "${ollama_url}/api/tags" >/dev/null 2>&1; then
                ollama_status="Online"
                if command -v jq >/dev/null 2>&1; then
                    models_list="$(curl -sf --max-time 1 "${ollama_url}/api/tags" | jq -r '.models[].name' 2>/dev/null | tr '\n' ' ')"
                fi
            fi
            out_lines+=("  Endpoint : ${ollama_url}")
            out_lines+=("  Status   : ${ollama_status}")
            out_lines+=("  Config   : ${TG_OLLAMA_MODEL:-unset}")
            [[ -n "$models_list" ]] && out_lines+=("  Models   : $(_tg_ui_truncate "$models_list" "$((mw - 13))")")
            out_lines+=("")
            if [[ -n "${_UI_AI_LAST_REPLY:-}" ]]; then
                out_lines+=("${_UI_GREEN}Last AI Response:${_UI_RST}")
                local rline
                while IFS= read -r rline; do
                    out_lines+=("  $(_tg_ui_truncate "$rline" "$((mw - 2))")")
                done <<< "$_UI_AI_LAST_REPLY"
            else
                out_lines+=("${_UI_DIM}  Press [p] to ask your local Ollama model a question (read-only, no shell execution).${_UI_RST}")
            fi
            while (( ${#out_lines[@]} < body_rows - 2 )); do
                out_lines+=("")
            done
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("${_UI_DIM}[p] Prompt local AI  [1] Dashboard  [Q] Quit${_UI_RST}")
            ;;
        6)
            out_lines+=("${_UI_GREEN}Productivity & System Reports${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            if [[ "$_DB_ONLINE" != "true" ]]; then
                out_lines+=("${_UI_YELLOW}Database offline. Run: tg db check${_UI_RST}")
            else
                local rep_raw
                if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
                    rep_raw="$(
                        _tg_ui_quiet_sqlite "
                            SELECT
                                COALESCE(SUM(CASE WHEN status = 'pending' THEN 1 ELSE 0 END), 0),
                                COALESCE(SUM(CASE WHEN status = 'in_progress' THEN 1 ELSE 0 END), 0),
                                COALESCE(SUM(CASE WHEN status = 'completed' THEN 1 ELSE 0 END), 0),
                                COALESCE(SUM(CASE WHEN status IN ('pending','in_progress') AND deadline IS NOT NULL AND datetime(deadline) < datetime('now') THEN 1 ELSE 0 END), 0),
                                COALESCE(SUM(CASE WHEN status = 'completed' AND datetime(completed_at) >= datetime('now', '-7 days') THEN 1 ELSE 0 END), 0),
                                COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE date(started_at) = date('now', 'localtime')), 0),
                                COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE datetime(started_at) >= datetime('now', '-7 days')), 0)
                            FROM tasks;
                        " -noheader -separator $'\x1f' || true
                    )"
                else
                    rep_raw="$(
                        _tg_ui_quiet_psql -t -A -F $'\x1f' -f - <<'SQL'
SELECT
    COUNT(*) FILTER (WHERE status = 'pending'),
    COUNT(*) FILTER (WHERE status = 'in_progress'),
    COUNT(*) FILTER (WHERE status = 'completed'),
    COUNT(*) FILTER (WHERE status IN ('pending','in_progress') AND deadline IS NOT NULL AND deadline < NOW()),
    COUNT(*) FILTER (WHERE status = 'completed' AND completed_at >= NOW() - INTERVAL '7 days'),
    COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE started_at::date = CURRENT_DATE), 0),
    COALESCE((SELECT SUM(COALESCE(actual_seconds, 0)) / 60 FROM focus_sessions WHERE started_at >= NOW() - INTERVAL '7 days'), 0)
FROM tasks;
SQL
                    )" || true
                fi
                local r_pend r_prog r_done r_over r_wk_done r_f_today r_f_week
                IFS=$'\x1f' read -r r_pend r_prog r_done r_over r_wk_done r_f_today r_f_week <<< "${rep_raw:-0|0|0|0|0|0|0}"
                out_lines+=("  Pending tasks           : ${r_pend:-0}")
                out_lines+=("  In-progress tasks       : ${r_prog:-0}")
                out_lines+=("  Completed (all time)    : ${r_done:-0}")
                out_lines+=("  Completed (last 7 days) : ${r_wk_done:-0}")
                out_lines+=("  Overdue active tasks    : ${r_over:-0}")
                out_lines+=("  Focus minutes (today)   : ${r_f_today:-0} min")
                out_lines+=("  Focus minutes (7 days)  : ${r_f_week:-0} min")
            fi
            while (( ${#out_lines[@]} < body_rows - 2 )); do
                out_lines+=("")
            done
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("${_UI_DIM}[r] Refresh  [1] Dashboard  [Q] Quit${_UI_RST}")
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
                local al_out al_line
                if [[ "$_DB_ACTIVE_BACKEND" == "sqlite" ]]; then
                    al_out="$(
                        _tg_ui_quiet_sqlite "
                            SELECT id, alert_type, severity, SUBSTR(message, 1, 48) AS message,
                                   SUBSTR(REPLACE(created_at, 'T', ' '), 1, 16) AS created
                            FROM alert_events
                            ORDER BY created_at DESC
                            LIMIT 6;
                        " -header -column || true
                    )"
                else
                    al_out="$(
                        _tg_ui_quiet_psql -f - <<'SQL'
SELECT id, alert_type, severity, LEFT(message, 48) AS message,
       TO_CHAR(created_at, 'YYYY-MM-DD HH24:MI') AS created
FROM alert_events
ORDER BY created_at DESC
LIMIT 6;
SQL
                    )" || true
                fi
                while IFS= read -r al_line; do
                    out_lines+=("  $(_tg_ui_truncate "$al_line" "$((mw - 2))")")
                done <<< "$al_out"
            fi
            while (( ${#out_lines[@]} < body_rows - 2 )); do
                out_lines+=("")
            done
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("${_UI_DIM}[r] Refresh  [1] Dashboard  [Q] Quit${_UI_RST}")
            ;;
        *)
            out_lines+=("${_UI_CYAN}Keyboard Shortcuts & Command Mode${_UI_RST}")
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("  [1]..[6], [A]   Switch screens (Dashboard, Tasks, Focus, System, AI, Reports, Alerts)")
            out_lines+=("  [j] / [k]       Move task selection down / up (or Up / Down arrows)")
            out_lines+=("  [x] / [Enter]   Complete or reopen the selected task")
            out_lines+=("  [a] / [e] / [d] Add, edit, or delete (with confirmation) a task")
            out_lines+=("  [Space] / [f]   Start / pause / resume live Focus Timer")
            out_lines+=("  [S]             Stop & save active Focus Session to PostgreSQL")
            out_lines+=("  [:]             Open Command Mode (:task add ..., :focus start 25, :q)")
            out_lines+=("  [r]             Force refresh tasks and system metrics")
            out_lines+=("  [q] / [Ctrl+C]  Quit Terminal Guardian cleanly")
            while (( ${#out_lines[@]} < body_rows - 2 )); do
                out_lines+=("")
            done
            out_lines+=("${_UI_BORDER}$(_tg_ui_repeat_char "─" "$mw")${_UI_RST}")
            out_lines+=("${_UI_DIM}Press [Esc] or [1] to return to Dashboard.${_UI_RST}")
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

    local footer_left="${_UI_DIM}[1] Dashboard  [2] Tasks  [3] Focus  [4] System  [5] AI  [6] Reports  [A] Alerts  [:] Cmd  [?] Help  [Q] Quit${_UI_RST}"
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

    if [[ "${_DB_ACTIVE_BACKEND:-postgres}" == "sqlite" && "${TG_CONFIG_OVERRIDE_ACTIVE:-false}" != "true" ]]; then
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

_tg_ui_ensure_task_modules() {
    if declare -F tg_load_module >/dev/null 2>&1; then
        tg_load_module "productivity/categories.sh"
        tg_load_module "productivity/tasks.sh"
    fi
}

_tg_ui_toggle_selected_task() {
    local idx="$1"
    if [[ "$_DB_ONLINE" != "true" ]] || (( idx < 0 || idx >= ${#_UI_TASK_ROWS[@]} )); then
        return 1
    fi

    local row id title priority status _due _cat
    IFS=$'\x1f' read -r id title priority status _due _cat <<< "${_UI_TASK_ROWS[idx]}"
    _tg_ui_ensure_task_modules

    if [[ "$status" == "completed" ]]; then
        tg_task_reopen "$id" >/dev/null 2>&1 && _UI_STATUS_MSG="Reopened task #${id}: ${title}"
    else
        tg_task_complete "$id" >/dev/null 2>&1 && _UI_STATUS_MSG="Completed task #${id}: ${title}"
    fi
}

_tg_ui_quick_add_task() {
    if [[ "$_DB_ONLINE" != "true" ]]; then
        _UI_STATUS_MSG="Database offline; cannot add task."
        return 1
    fi

    tput cnorm 2>/dev/null || true
    printf '\r\033[K'
    local title priority category deadline estimate
    read -r -p "New task title (blank cancels): " title
    if [[ -z "${title//[[:space:]]/}" ]]; then
        tput civis 2>/dev/null || true
        _UI_STATUS_MSG="Cancelled."
        return 0
    fi
    printf '\033[K'
    read -r -p "Priority [low|medium|high|critical] (medium): " priority
    [[ -z "$priority" ]] && priority="medium"
    read -r -p "Category (optional): " category
    read -r -p "Deadline YYYY-MM-DD (optional): " deadline
    read -r -p "Estimated minutes (optional): " estimate
    tput civis 2>/dev/null || true

    _tg_ui_ensure_task_modules
    local -a args=( "$title" --priority "$priority" )
    [[ -n "${category//[[:space:]]/}" ]] && args+=( --category "$category" )
    [[ -n "${deadline//[[:space:]]/}" ]] && args+=( --deadline "$deadline" )
    [[ -n "${estimate//[[:space:]]/}" ]] && args+=( --estimate "$estimate" )

    local out
    if out="$(tg_task_add "${args[@]}" 2>&1)"; then
        _UI_STATUS_MSG="$out"
    else
        _UI_STATUS_MSG="Error: ${out}"
    fi
}

_tg_ui_edit_selected_task() {
    local idx="$1"
    if [[ "$_DB_ONLINE" != "true" ]] || (( idx < 0 || idx >= ${#_UI_TASK_ROWS[@]} )); then
        _UI_STATUS_MSG="No task selected."
        return 1
    fi

    local row id title priority status due_label cat_name
    IFS=$'\x1f' read -r id title priority status due_label cat_name <<< "${_UI_TASK_ROWS[idx]}"

    tput cnorm 2>/dev/null || true
    printf '\r\033[K'
    local new_title new_prio new_status new_deadline
    read -r -p "Edit #$id title [${title}] (Enter keeps): " new_title
    read -r -p "Priority [${priority}] (low|medium|high|critical): " new_prio
    read -r -p "Status [${status}] (pending|in_progress|completed|cancelled): " new_status
    read -r -p "Deadline YYYY-MM-DD (blank keeps, 'none' clears): " new_deadline
    tput civis 2>/dev/null || true

    local -a args=( "$id" )
    [[ -n "${new_title//[[:space:]]/}" ]] && args+=( --title "$new_title" )
    [[ -n "${new_prio//[[:space:]]/}" ]] && args+=( --priority "$new_prio" )
    [[ -n "${new_status//[[:space:]]/}" ]] && args+=( --status "$new_status" )
    [[ -n "${new_deadline//[[:space:]]/}" ]] && args+=( --deadline "$new_deadline" )

    if (( ${#args[@]} == 1 )); then
        _UI_STATUS_MSG="No changes made."
        return 0
    fi

    _tg_ui_ensure_task_modules
    local out
    if out="$(tg_task_update "${args[@]}" 2>&1)"; then
        _UI_STATUS_MSG="$out"
    else
        _UI_STATUS_MSG="Error: ${out}"
    fi
}

_tg_ui_delete_selected_task() {
    local idx="$1"
    if [[ "$_DB_ONLINE" != "true" ]] || (( idx < 0 || idx >= ${#_UI_TASK_ROWS[@]} )); then
        _UI_STATUS_MSG="No task selected."
        return 1
    fi

    local row id title _p _s _d _c
    IFS=$'\x1f' read -r id title _p _s _d _c <<< "${_UI_TASK_ROWS[idx]}"

    tput cnorm 2>/dev/null || true
    printf '\r\033[K'
    local confirm
    read -r -p "Delete task #$id '$title'? [y/N]: " confirm
    tput civis 2>/dev/null || true

    if [[ ! "$confirm" =~ ^[Yy]([Ee][Ss])?$ ]]; then
        _UI_STATUS_MSG="Delete cancelled."
        return 0
    fi

    _tg_ui_ensure_task_modules
    local out
    if out="$(tg_task_delete "$id" --yes 2>&1)"; then
        _UI_STATUS_MSG="$out"
    else
        _UI_STATUS_MSG="Error: ${out}"
    fi
}

_tg_ui_prompt_ai() {
    local ollama_url="${TG_OLLAMA_HOST:-http://127.0.0.1:11434}"
    local model="${TG_OLLAMA_MODEL:-}"

    if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        _UI_STATUS_MSG="curl and jq are required for AI prompts."
        return 1
    fi

    if [[ -z "$model" ]]; then
        model="$(curl -sf --max-time 1 "${ollama_url}/api/tags" 2>/dev/null | jq -r '.models[0].name // empty' 2>/dev/null || true)"
    fi
    if [[ -z "$model" ]]; then
        _UI_STATUS_MSG="No local Ollama model available. Run: ollama pull <model>"
        return 1
    fi

    tput cnorm 2>/dev/null || true
    printf '\r\033[K'
    local prompt_text
    read -r -p "Ask AI ($model): " prompt_text
    tput civis 2>/dev/null || true
    [[ -z "${prompt_text//[[:space:]]/}" ]] && { _UI_STATUS_MSG="Cancelled."; return 0; }

    local payload reply
    payload="$(jq -n --arg m "$model" --arg p "$prompt_text" '{model: $m, prompt: $p, stream: false}')"
    if reply="$(curl -sf --max-time 20 "${ollama_url}/api/generate" -H 'Content-Type: application/json' -d "$payload" | jq -r '.response // empty' 2>/dev/null)" && [[ -n "$reply" ]]; then
        _UI_AI_LAST_REPLY="$(printf '%s\n' "$reply" | head -n 10)"
        _UI_STATUS_MSG="AI replied."
    else
        _UI_STATUS_MSG="Failed to reach Ollama at ${ollama_url}."
    fi
}

_tg_ui_run_command_mode() {
    local -n view_ref=$1
    local -n quit_ref=$2

    tput cnorm 2>/dev/null || true
    printf '\r\033[K'
    local cmd_line
    read -r -p ":" cmd_line
    tput civis 2>/dev/null || true

    cmd_line="${cmd_line#"${cmd_line%%[![:space:]]*}"}"
    cmd_line="${cmd_line%"${cmd_line##*[![:space:]]}"}"
    [[ -z "$cmd_line" ]] && return 0

    local cmd arg1 rest
    read -r cmd arg1 rest <<< "$cmd_line"

    case "$cmd" in
        q|quit|exit)
            quit_ref="true"
            ;;
        dashboard|dash) view_ref="1" ;;
        tasks)          view_ref="2" ;;
        focus)
            case "${arg1:-}" in
                start)
                    if [[ "$rest" =~ ^[1-9][0-9]*$ ]]; then
                        _FOCUS_PLANNED_MIN="$rest"
                    fi
                    [[ "$_FOCUS_STATE" != "running" ]] && _tg_ui_focus_start_or_toggle
                    view_ref="3"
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
        refresh)        _UI_STATUS_MSG="Refreshed." ;;
        task)
            _tg_ui_ensure_task_modules
            case "${arg1:-}" in
                add)      _UI_STATUS_MSG="$(tg_task_add "$rest" 2>&1 || true)" ;;
                complete) _UI_STATUS_MSG="$(tg_task_complete "$rest" 2>&1 || true)" ;;
                reopen)   _UI_STATUS_MSG="$(tg_task_reopen "$rest" 2>&1 || true)" ;;
                delete)   _UI_STATUS_MSG="$(tg_task_delete "$rest" --yes 2>&1 || true)" ;;
                *)        _UI_STATUS_MSG="Usage: :task add <title> | complete <id> | reopen <id> | delete <id>" ;;
            esac
            ;;
        *)
            _UI_STATUS_MSG="Unknown command: :${cmd} (try :tasks, :focus, :system, :help, :q)"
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
                *)    out_key="ESC" ;;
            esac
        else
            out_key="ESC"
        fi
    else
        out_key="$ch"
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
    _tg_ui_focus_init
    _tg_ui_collect_system_metrics
    _tg_ui_collect_db_data 8 "false" ""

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
    local tick_counter=0
    local quit_requested="false"
    local key=""

    _tg_ui_cleanup() {
        tput cnorm 2>/dev/null || true
        tput rmcup 2>/dev/null || true
    }
    trap '_tg_ui_cleanup' EXIT INT TERM
    trap 'tick_counter=5' WINCH

    tput smcup 2>/dev/null || true
    tput civis 2>/dev/null || true

    while [[ "$quit_requested" != "true" ]]; do
        printf '\033[H'
        _tg_ui_render_screen "$active_view" "$selected_idx" "$_UI_STATUS_MSG" "$show_all_tasks" "$search_query"
        printf '\033[J'
        _UI_STATUS_MSG=""

        _tg_ui_read_key key

        _tg_ui_focus_tick

        case "$key" in
            TICK)
                _tg_ui_collect_system_metrics
                tick_counter=$(( tick_counter + 1 ))
                if (( tick_counter >= 5 )); then
                    tick_counter=0
                    local db_lim=10
                    [[ "$active_view" == "2" ]] && db_lim=40
                    _tg_ui_collect_db_data "$db_lim" "$show_all_tasks" "$search_query"
                fi
                continue
                ;;
            q|Q)
                if [[ "$_FOCUS_STATE" == "running" ]]; then
                    _tg_ui_focus_stop
                fi
                break
                ;;
            1|3|4|5|6)
                active_view="$key"
                if [[ "$key" == "1" ]]; then
                    _tg_ui_collect_db_data 10 "false" ""
                fi
                ;;
            2)
                active_view="2"
                _tg_ui_collect_db_data 40 "$show_all_tasks" "$search_query"
                selected_idx=0
                ;;
            A)
                active_view="A"
                ;;
            '?')
                active_view="?"
                ;;
            ESC)
                active_view="1"
                _tg_ui_collect_db_data 10 "false" ""
                ;;
            j|DOWN)
                if (( ${#_UI_TASK_ROWS[@]} > 0 && selected_idx < ${#_UI_TASK_ROWS[@]} - 1 )); then
                    selected_idx=$(( selected_idx + 1 ))
                fi
                ;;
            k|UP)
                if (( selected_idx > 0 )); then
                    selected_idx=$(( selected_idx - 1 ))
                fi
                ;;
            x|X|"")
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_toggle_selected_task "$selected_idx" || true
                    local lim=10
                    [[ "$active_view" == "2" ]] && lim=40
                    _tg_ui_collect_db_data "$lim" "$show_all_tasks" "$search_query"
                    if (( selected_idx >= ${#_UI_TASK_ROWS[@]} && selected_idx > 0 )); then
                        selected_idx=$(( ${#_UI_TASK_ROWS[@]} - 1 ))
                    fi
                fi
                ;;
            a)
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_quick_add_task || true
                    local lim=10
                    [[ "$active_view" == "2" ]] && lim=40
                    _tg_ui_collect_db_data "$lim" "$show_all_tasks" "$search_query"
                    selected_idx=0
                fi
                ;;
            e)
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_edit_selected_task "$selected_idx" || true
                    local lim=10
                    [[ "$active_view" == "2" ]] && lim=40
                    _tg_ui_collect_db_data "$lim" "$show_all_tasks" "$search_query"
                fi
                ;;
            d)
                if [[ "$active_view" == "1" || "$active_view" == "2" ]]; then
                    _tg_ui_delete_selected_task "$selected_idx" || true
                    local lim=10
                    [[ "$active_view" == "2" ]] && lim=40
                    _tg_ui_collect_db_data "$lim" "$show_all_tasks" "$search_query"
                    if (( selected_idx >= ${#_UI_TASK_ROWS[@]} && selected_idx > 0 )); then
                        selected_idx=$(( ${#_UI_TASK_ROWS[@]} - 1 ))
                    fi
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
                    _tg_ui_collect_db_data 40 "$show_all_tasks" "$search_query"
                    selected_idx=0
                fi
                ;;
            /)
                if [[ "$active_view" == "2" ]]; then
                    tput cnorm 2>/dev/null || true
                    printf '\r\033[K'
                    read -r -p "Search tasks (blank clears): " search_query
                    tput civis 2>/dev/null || true
                    _tg_ui_collect_db_data 40 "$show_all_tasks" "$search_query"
                    selected_idx=0
                fi
                ;;
            " "|f|s)
                if [[ "$active_view" == "1" || "$active_view" == "3" ]]; then
                    _tg_ui_focus_start_or_toggle
                fi
                ;;
            S)
                if [[ "$active_view" == "1" || "$active_view" == "3" ]]; then
                    _tg_ui_focus_stop
                    _tg_ui_collect_db_data 10 "$show_all_tasks" "$search_query"
                fi
                ;;
            +)
                if [[ "$active_view" == "3" && "$_FOCUS_STATE" == "idle" ]]; then
                    _FOCUS_PLANNED_MIN=$(( _FOCUS_PLANNED_MIN + 5 ))
                    _FOCUS_REMAINING_SEC=$(( _FOCUS_PLANNED_MIN * 60 ))
                    _UI_STATUS_MSG="Focus duration set to ${_FOCUS_PLANNED_MIN}m."
                fi
                ;;
            -)
                if [[ "$active_view" == "3" && "$_FOCUS_STATE" == "idle" && _FOCUS_PLANNED_MIN -gt 5 ]]; then
                    _FOCUS_PLANNED_MIN=$(( _FOCUS_PLANNED_MIN - 5 ))
                    _FOCUS_REMAINING_SEC=$(( _FOCUS_PLANNED_MIN * 60 ))
                    _UI_STATUS_MSG="Focus duration set to ${_FOCUS_PLANNED_MIN}m."
                fi
                ;;
            t)
                if [[ "$active_view" == "3" && "$_DB_ONLINE" == "true" ]]; then
                    tput cnorm 2>/dev/null || true
                    printf '\r\033[K'
                    local tid ttitle
                    read -r -p "Task ID to focus on (blank clears): " tid
                    tput civis 2>/dev/null || true
                    if [[ -z "${tid//[[:space:]]/}" ]]; then
                        _FOCUS_TASK_ID=""
                        _FOCUS_TASK_TITLE=""
                        _UI_STATUS_MSG="Cleared focus task."
                    elif [[ "$tid" =~ ^[1-9][0-9]*$ ]]; then
                        if [[ "${_DB_ACTIVE_BACKEND:-postgres}" == "sqlite" ]]; then
                            ttitle="$(_tg_ui_quiet_sqlite "SELECT title FROM tasks WHERE id = ${tid} LIMIT 1;" -noheader || true)"
                        else
                            ttitle="$(_tg_ui_quiet_psql -t -A -v tid="$tid" -f - <<< "SELECT title FROM tasks WHERE id = :'tid'::BIGINT LIMIT 1;" || true)"
                        fi
                        if [[ -n "$ttitle" ]]; then
                            _FOCUS_TASK_ID="$tid"
                            _FOCUS_TASK_TITLE="$ttitle"
                            _UI_STATUS_MSG="Focus target: #${tid} ${ttitle}"
                        else
                            _UI_STATUS_MSG="Task #${tid} not found."
                        fi
                    else
                        _UI_STATUS_MSG="Invalid task ID."
                    fi
                fi
                ;;
            p)
                if [[ "$active_view" == "5" ]]; then
                    _tg_ui_prompt_ai || true
                fi
                ;;
            :)
                _tg_ui_run_command_mode active_view quit_requested
                _tg_ui_collect_db_data 40 "$show_all_tasks" "$search_query"
                ;;
            r|R)
                _tg_ui_collect_system_metrics
                if declare -F tg_db_reset_backend_cache >/dev/null 2>&1; then
                    tg_db_reset_backend_cache
                fi
                local lim=10
                [[ "$active_view" == "2" ]] && lim=40
                _tg_ui_collect_db_data "$lim" "$show_all_tasks" "$search_query"
                _UI_STATUS_MSG="Refreshed."
                ;;
            *)
                ;;
        esac
    done

    _tg_ui_cleanup
    trap - EXIT INT TERM WINCH
}
