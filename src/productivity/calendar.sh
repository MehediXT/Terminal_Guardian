#!/usr/bin/env bash
# Month calendar of task deadlines: shared by `tg calendar` and the dashboard [7].
# Date arithmetic is pure Bash (no `date` forks) so the TUI stays responsive.

if [[ -n "${_TG_CALENDAR_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CALENDAR_LOADED=1

# ---------------------------------------------------------------------------
# Pure date helpers (proleptic Gregorian)
# ---------------------------------------------------------------------------

_tg_cal_is_leap() {
    local y=$1
    (( (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ))
}

# Days in month: _tg_cal_days_in_month <var> <year> <month>
_tg_cal_days_in_month() {
    local -n _dim_out=$1
    local _dim_y=$2 _dim_m=$((10#$3))
    case "$_dim_m" in
        1|3|5|7|8|10|12) _dim_out=31 ;;
        4|6|9|11)        _dim_out=30 ;;
        2) if _tg_cal_is_leap "$_dim_y"; then _dim_out=29; else _dim_out=28; fi ;;
    esac
}

# Day number (days since a fixed epoch) for a date; (n + 1) % 7 is the weekday, 0=Sun.
#   _tg_cal_to_days <var> <y> <m> <d>
_tg_cal_to_days() {
    local -n _td_out=$1
    local _td_y=$2 _td_m=$((10#$3)) _td_d=$((10#$4))
    (( _td_m <= 2 )) && { _td_y=$(( _td_y - 1 )); _td_m=$(( _td_m + 12 )); }
    _td_out=$(( 365 * _td_y + _td_y / 4 - _td_y / 100 + _td_y / 400 + (153 * (_td_m - 3) + 2) / 5 + _td_d - 307 ))
}

# Inverse of _tg_cal_to_days: _tg_cal_from_days <n> <y_var> <m_var> <d_var>
_tg_cal_from_days() {
    # Internal names are prefixed so they never shadow the caller's variables.
    local _fd_n=$(( $1 + 306 ))
    local -n _fd_y=$2 _fd_m=$3 _fd_d=$4
    local _fd_yy=$(( (10000 * _fd_n + 14780) / 3652425 ))
    local _fd_ddd=$(( _fd_n - (365 * _fd_yy + _fd_yy / 4 - _fd_yy / 100 + _fd_yy / 400) ))
    if (( _fd_ddd < 0 )); then
        _fd_yy=$(( _fd_yy - 1 ))
        _fd_ddd=$(( _fd_n - (365 * _fd_yy + _fd_yy / 4 - _fd_yy / 100 + _fd_yy / 400) ))
    fi
    local _fd_mi=$(( (100 * _fd_ddd + 52) / 3060 ))
    _fd_m=$(( (_fd_mi + 2) % 12 + 1 ))
    _fd_y=$(( _fd_yy + (_fd_mi + 2) / 12 ))
    _fd_d=$(( _fd_ddd - (_fd_mi * 306 + 5) / 10 + 1 ))
}

# Weekday of a date, 0=Sunday..6=Saturday.
_tg_cal_weekday() {
    local -n _wd_out=$1
    local _wd_n
    _tg_cal_to_days _wd_n "$2" "$3" "$4"
    _wd_out=$(( (_wd_n + 1) % 7 ))
}

# Index of the first column: sat=6, sun=0, mon=1 (TG_CALENDAR_WEEK_START).
_tg_cal_week_start_index() {
    local -n _ws_out=$1
    case "${TG_CALENDAR_WEEK_START:-sun}" in
        sat|Sat|SAT|saturday) _ws_out=6 ;;
        mon|Mon|MON|monday)   _ws_out=1 ;;
        *)                    _ws_out=0 ;;
    esac
}

_TG_CAL_MONTHS=(January February March April May June July August September October November December)
_TG_CAL_WDAYS=(Su Mo Tu We Th Fr Sa)

# ---------------------------------------------------------------------------
# Colors (independent of the dashboard so the CLI can use them too)
# ---------------------------------------------------------------------------

_tg_cal_colors() {
    if [[ "${1:-off}" == "on" ]]; then
        _CAL_RST=$'\033[0m'
        _CAL_BOLD=$'\033[1m'
        _CAL_DIM=$'\033[38;5;245m'
        _CAL_SEL=$'\033[7m'
        _CAL_TODAY=$'\033[1;4;32m'
        _CAL_RED=$'\033[1;31m'
        _CAL_YEL=$'\033[1;33m'
        _CAL_GRN=$'\033[0;32m'
        _CAL_HEAD=$'\033[1;36m'
    else
        _CAL_RST="" _CAL_BOLD="" _CAL_DIM="" _CAL_SEL="" _CAL_TODAY=""
        _CAL_RED="" _CAL_YEL="" _CAL_GRN="" _CAL_HEAD=""
    fi
}

# ---------------------------------------------------------------------------
# Data
# ---------------------------------------------------------------------------

# Print the non-cancelled tasks whose deadline (local time) falls in a month or
# on a day, one per line, \x1f-separated:
#   date(YYYY-MM-DD) time(HH:MM) id title priority status overdue(0|1)
#   tg_cal_tasks_rows <YYYY-MM | YYYY-MM-DD>
tg_cal_tasks_rows() {
    local prefix="$1"
    if [[ ! "$prefix" =~ ^[0-9]{4}-[0-9]{2}(-[0-9]{2})?$ ]]; then
        tg_log_error "Invalid calendar period: $prefix (expected YYYY-MM or YYYY-MM-DD)"
        return "$TG_EXIT_USAGE"
    fi
    # The prefix is regex-validated above, so it is safe to embed for SQLite.
    tg_db_select "
SELECT TO_CHAR(deadline, 'YYYY-MM-DD'), TO_CHAR(deadline, 'HH24:MI'), id::TEXT, title, priority, status,
       CASE WHEN status IN ('pending', 'in_progress') AND deadline < NOW() THEN '1' ELSE '0' END
FROM tasks
WHERE deadline IS NOT NULL
  AND status <> 'cancelled'
  AND TO_CHAR(deadline, 'YYYY-MM-DD') LIKE :'cal_prefix' || '%'
ORDER BY deadline ASC, id ASC;" "
SELECT strftime('%Y-%m-%d', deadline, 'localtime'), strftime('%H:%M', deadline, 'localtime'),
       CAST(id AS TEXT), title, priority, status,
       CASE WHEN status IN ('pending', 'in_progress') AND datetime(deadline) < datetime('now') THEN '1' ELSE '0' END
FROM tasks
WHERE deadline IS NOT NULL
  AND status <> 'cancelled'
  AND strftime('%Y-%m-%d', deadline, 'localtime') LIKE '${prefix}%'
ORDER BY datetime(deadline) ASC, id ASC;" \
        -v cal_prefix="$prefix"
}

# Parse rows from tg_cal_tasks_rows into per-day counters and the row list.
#   _CAL_ACTIVE[d] active tasks due that day, _CAL_OVER[d] overdue ones,
#   _CAL_DONE[d] completed ones, _CAL_ROWS all rows.
_tg_cal_load_rows() {
    declare -gA _CAL_ACTIVE=() _CAL_OVER=() _CAL_DONE=()
    declare -ga _CAL_ROWS=()
    local line ds _t _id _ti _p st ov d
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        IFS=$'\x1f' read -r ds _t _id _ti _p st ov <<< "$line"
        [[ "$ds" =~ ^[0-9]{4}-[0-9]{2}-([0-9]{2})$ ]] || continue
        d=$(( 10#${BASH_REMATCH[1]} ))
        _CAL_ROWS+=("$line")
        if [[ "$st" == "completed" ]]; then
            _CAL_DONE[$d]=$(( ${_CAL_DONE[$d]:-0} + 1 ))
        else
            _CAL_ACTIVE[$d]=$(( ${_CAL_ACTIVE[$d]:-0} + 1 ))
            if [[ "$ov" == "1" ]]; then
                _CAL_OVER[$d]=$(( ${_CAL_OVER[$d]:-0} + 1 ))
            fi
        fi
    done <<< "${1:-}"
    return 0
}

# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------

# Width of the month grid in columns.
TG_CAL_GRID_WIDTH=35

# Build the month grid (title, weekday header, 6 week rows) into an array.
# Uses the counters from _tg_cal_load_rows. Each cell is " DDm " (5 columns):
# m is ! (overdue), • (due), ✓ (all done) or blank.
#   tg_cal_grid_lines <year> <month> <selected_day|0> <out_array>
tg_cal_grid_lines() {
    local y=$1 m=$((10#$2)) sel=$((10#$3))
    local -n _gl_out=$4
    _gl_out=()

    local ty tm td
    printf -v ty '%(%Y)T' -1
    printf -v tm '%(%m)T' -1
    printf -v td '%(%d)T' -1
    tm=$((10#$tm)); td=$((10#$td))

    local title="${_TG_CAL_MONTHS[m - 1]} ${y}"
    local lpad=$(( (TG_CAL_GRID_WIDTH - ${#title}) / 2 ))
    local line
    printf -v line '%*s%s%s%s' "$lpad" "" "$_CAL_HEAD" "$title" "$_CAL_RST"
    _gl_out+=("$line")

    local ws i
    _tg_cal_week_start_index ws
    line=""
    for (( i = 0; i < 7; i++ )); do
        local wd=$(( (ws + i) % 7 ))
        local col="$_CAL_BOLD"
        (( wd == 5 || wd == 6 )) && [[ "$ws" == "6" ]] && col="$_CAL_DIM"
        (( wd == 0 || wd == 6 )) && [[ "$ws" != "6" ]] && col="$_CAL_DIM"
        line+=" ${col}${_TG_CAL_WDAYS[wd]}${_CAL_RST}  "
    done
    _gl_out+=("$line")

    local first_wd days
    _tg_cal_weekday first_wd "$y" "$m" 1
    _tg_cal_days_in_month days "$y" "$m"
    local lead=$(( (first_wd - ws + 7) % 7 ))

    local cell=0 d=1 row mark num style
    local w
    for (( w = 0; w < 6; w++ )); do
        row=""
        for (( i = 0; i < 7; i++ )); do
            if (( cell < lead || d > days )); then
                row+="     "
            else
                mark=" "
                if (( ${_CAL_OVER[$d]:-0} > 0 )); then
                    mark="${_CAL_RED}!"
                elif (( ${_CAL_ACTIVE[$d]:-0} > 0 )); then
                    mark="${_CAL_YEL}•"
                elif (( ${_CAL_DONE[$d]:-0} > 0 )); then
                    mark="${_CAL_GRN}✓"
                fi
                printf -v num '%2d' "$d"
                style=""
                (( y == ty && m == tm && d == td )) && style="$_CAL_TODAY"
                if (( d == sel )); then
                    row+=" ${_CAL_SEL}${style}${num}${_CAL_RST}${_CAL_SEL}${mark}${_CAL_RST} "
                else
                    row+=" ${style}${num}${_CAL_RST}${mark}${_CAL_RST} "
                fi
                d=$(( d + 1 ))
            fi
            cell=$(( cell + 1 ))
        done
        _gl_out+=("$row")
    done
    return 0
}

# Lines describing the tasks due on one day (from _CAL_ROWS).
#   tg_cal_day_lines <YYYY-MM-DD> <width> <out_array>
tg_cal_day_lines() {
    local day="$1" width="$2"
    local -n _dl_out=$3
    _dl_out=()
    local line ds t id title prio st ov mark col title_w n=0
    title_w=$(( width - 22 ))
    (( title_w < 8 )) && title_w=8
    for line in "${_CAL_ROWS[@]}"; do
        IFS=$'\x1f' read -r ds t id title prio st ov <<< "$line"
        [[ "$ds" == "$day" ]] || continue
        n=$(( n + 1 ))
        if [[ "$st" == "completed" ]]; then
            mark="${_CAL_GRN}[✓]"; col="$_CAL_DIM"
        elif [[ "$ov" == "1" ]]; then
            mark="${_CAL_RED}[!]"; col=""
        else
            mark="[ ]"; col=""
        fi
        (( ${#title} > title_w )) && title="${title:0:$((title_w - 1))}…"
        case "$prio" in
            critical) prio="crit" ;;
            medium)   prio="med" ;;
        esac
        printf -v line '%s%s %s%5s  #%-4s %-*s %s%s' \
            "$mark" "$_CAL_RST" "$col" "$t" "$id" "$title_w" "$title" "$prio" "$_CAL_RST"
        _dl_out+=("$line")
    done
    (( n == 0 )) && _dl_out+=("${_CAL_DIM}No tasks due this day.${_CAL_RST}")
    return 0
}

# ---------------------------------------------------------------------------
# CLI: tg calendar
# ---------------------------------------------------------------------------

tg_calendar_usage() {
    cat <<'EOF'
Usage: tg calendar [YYYY-MM | next | prev | +N | -N] [options]

Show a month calendar with task deadlines marked, followed by the tasks due
that month (or on one day with --day).

  •  active task due     !  overdue task     ✓  only completed tasks
  Today is underlined (with color); with --day that day is highlighted.

Options:
  -d, --day YYYY-MM-DD      Show the month of that day and only its tasks
  -w, --week-start DAY      First column: sun (default), mon or sat
                            (or set TG_CALENDAR_WEEK_START in the config)
  -h, --help                Show this help

Examples:
  tg calendar
  tg calendar next
  tg calendar 2027-01
  tg calendar --day 2026-12-24
EOF
}

tg_calendar_cmd() {
    local y m sel=0 day_filter=""
    printf -v y '%(%Y)T' -1
    printf -v m '%(%m)T' -1
    m=$((10#$m))

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help|help)
                tg_calendar_usage
                return "$TG_EXIT_OK"
                ;;
            -d|--day)
                if [[ $# -lt 2 || ! "$2" =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]]; then
                    tg_log_error "--day expects YYYY-MM-DD"
                    return "$TG_EXIT_USAGE"
                fi
                y=${BASH_REMATCH[1]}; m=$((10#${BASH_REMATCH[2]})); sel=$((10#${BASH_REMATCH[3]}))
                local dim
                if (( m < 1 || m > 12 )); then
                    tg_log_error "Invalid date: $2"
                    return "$TG_EXIT_USAGE"
                fi
                _tg_cal_days_in_month dim "$y" "$m"
                if (( sel < 1 || sel > dim )); then
                    tg_log_error "Invalid date: $2"
                    return "$TG_EXIT_USAGE"
                fi
                day_filter="$2"
                shift 2
                ;;
            -w|--week-start)
                if [[ $# -lt 2 || ! "$2" =~ ^(sun|mon|sat)$ ]]; then
                    tg_log_error "--week-start expects sun, mon or sat"
                    return "$TG_EXIT_USAGE"
                fi
                TG_CALENDAR_WEEK_START="$2"
                shift 2
                ;;
            next|prev|+[0-9]*|-[0-9]*)
                local delta
                case "$1" in
                    next) delta=1 ;;
                    prev) delta=-1 ;;
                    *)
                        if [[ ! "$1" =~ ^[+-][0-9]{1,3}$ ]]; then
                            tg_log_error "Invalid month offset: $1"
                            return "$TG_EXIT_USAGE"
                        fi
                        delta=$(( 10#${1:1} ))
                        [[ "${1:0:1}" == "-" ]] && delta=$(( -delta ))
                        ;;
                esac
                local idx=$(( y * 12 + m - 1 + delta ))
                y=$(( idx / 12 )); m=$(( idx % 12 + 1 ))
                shift
                ;;
            [0-9][0-9][0-9][0-9]-[0-9][0-9])
                y=$((10#${1:0:4})); m=$((10#${1:5:2}))
                if (( m < 1 || m > 12 )); then
                    tg_log_error "Invalid month: $1"
                    return "$TG_EXIT_USAGE"
                fi
                shift
                ;;
            *)
                tg_log_error "Unknown calendar argument: $1"
                printf 'Run "tg calendar --help" for usage.\n' >&2
                return "$TG_EXIT_USAGE"
                ;;
        esac
    done

    if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
        _tg_cal_colors on
    else
        _tg_cal_colors off
    fi

    local ym rows="" db_ok="true"
    printf -v ym '%04d-%02d' "$y" "$m"
    if ! rows="$(tg_cal_tasks_rows "$ym")"; then
        db_ok="false"
        rows=""
    fi
    _tg_cal_load_rows "$rows"

    local -a grid=()
    tg_cal_grid_lines "$y" "$m" "$sel" grid
    printf '%s\n' "${grid[@]}"
    printf '%s  • due  %s!%s overdue  %s✓%s done%s\n\n' \
        "$_CAL_DIM" "$_CAL_RED" "$_CAL_DIM" "$_CAL_GRN" "$_CAL_DIM" "$_CAL_RST"

    if [[ "$db_ok" != "true" ]]; then
        tg_log_warn "Could not read tasks from the database; showing the calendar only."
        return "$TG_EXIT_OK"
    fi

    local -a lines=()
    if [[ -n "$day_filter" ]]; then
        printf '%sTasks due %s%s\n' "$_CAL_BOLD" "$day_filter" "$_CAL_RST"
        tg_cal_day_lines "$day_filter" 72 lines
        printf '  %s\n' "${lines[@]}"
        return "$TG_EXIT_OK"
    fi

    if (( ${#_CAL_ROWS[@]} == 0 )); then
        printf '%sNo task deadlines in %s %s.%s\n' "$_CAL_DIM" "${_TG_CAL_MONTHS[m - 1]}" "$y" "$_CAL_RST"
        return "$TG_EXIT_OK"
    fi

    local line ds last="" wd dd
    for line in "${_CAL_ROWS[@]}"; do
        ds="${line%%$'\x1f'*}"
        [[ "$ds" == "$last" ]] && continue
        last="$ds"
        dd=$((10#${ds:8:2}))
        _tg_cal_weekday wd "$y" "$m" "$dd"
        printf '%s%s %s%s\n' "$_CAL_BOLD" "${_TG_CAL_WDAYS[wd]}" "$ds" "$_CAL_RST"
        tg_cal_day_lines "$ds" 72 lines
        printf '  %s\n' "${lines[@]}"
    done
    return "$TG_EXIT_OK"
}
