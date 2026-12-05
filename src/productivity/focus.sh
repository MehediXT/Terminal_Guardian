#!/usr/bin/env bash
# Focus session tracking for Terminal Guardian.
#
# The active session is persisted in "$TG_STATE_DIR/focus_session" (plus a
# 'running' row in focus_sessions), so a timer started from the CLI is visible
# in the dashboard and vice versa, and survives closing either one.

if [[ -n "${_TG_PRODUCTIVITY_FOCUS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_FOCUS_LOADED=1

tg_focus_usage() {
    cat <<'EOF'
Usage: tg focus <subcommand> [options]

Subcommands:
  start [--task <id>] [--minutes <n>|--preset <name>] [--watch]
                     Start a focus session (default length: TG_FOCUS_MINUTES).
                     Minutes: any length from 1 to 600. Presets: quick (15),
                     pomodoro (25), deep (50), long (90), or TG_FOCUS_PRESETS.
  status             Show the active session and time remaining
  watch              Show a live countdown (Ctrl+C leaves the session running)
  pause              Pause the active focus session
  resume             Resume a paused focus session
  stop [--cancel] [--note <text>]
                     Stop and record the session (completed if the planned time
                     was reached, otherwise interrupted; --cancel discards it)
  history [--limit <n>] [--task <id>]
                     Show recent focus sessions with totals
  break [--minutes <n>] [--long]
                     Start a break timer now (it starts automatically after a
                     completed session when TG_AUTO_BREAK=true)
  skip               End the current break
  presets            List the focus length presets

Breaks: TG_BREAK_MINUTES (short), TG_LONG_BREAK_MINUTES after every
TG_LONG_BREAK_EVERY completed sessions. A sound plays when a session or break
ends (TG_SOUND_ENABLED, TG_SOUND_FILE).
EOF
}

# ---------------------------------------------------------------------------
# Session state (file-backed)
# ---------------------------------------------------------------------------

tg_focus_state_file() {
    printf '%s/focus_session' "${TG_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/terminal-guardian}"
}

_tg_focus_reset_vars() {
    _FS_ID=""; _FS_BACKEND=""; _FS_TASK_ID=""; _FS_TASK_TITLE=""
    _FS_PLANNED_MIN=0; _FS_ACCUM_SEC=0; _FS_SEG_START=0; _FS_STARTED_ISO=""
    _FS_ELAPSED=0; _FS_REMAINING=0; _FS_STATE="idle"
}

# Load the active session into _FS_* variables. Returns 1 when there is none.
tg_focus_load() {
    _tg_focus_reset_vars
    local file
    file="$(tg_focus_state_file)"
    [[ -f "$file" ]] || return 1

    local key val
    while IFS='=' read -r key val; do
        case "$key" in
            id)          [[ "$val" =~ ^[0-9]+$ ]] && _FS_ID="$val" ;;
            backend)     [[ "$val" == "postgres" || "$val" == "sqlite" ]] && _FS_BACKEND="$val" ;;
            task_id)     [[ "$val" =~ ^[0-9]+$ ]] && _FS_TASK_ID="$val" ;;
            task_title)  _FS_TASK_TITLE="$val" ;;
            planned_min) [[ "$val" =~ ^[1-9][0-9]*$ ]] && _FS_PLANNED_MIN="$val" ;;
            accum_sec)   [[ "$val" =~ ^[0-9]+$ ]] && _FS_ACCUM_SEC="$val" ;;
            seg_start)   [[ "$val" =~ ^[0-9]+$ ]] && _FS_SEG_START="$val" ;;
            started_iso) _FS_STARTED_ISO="$val" ;;
            *) ;;
        esac
    done < "$file"

    if (( _FS_PLANNED_MIN <= 0 )); then
        tg_log_warn "Ignoring corrupt focus state file: $file"
        _tg_focus_reset_vars
        return 1
    fi
    tg_focus_compute
    return 0
}

# Recompute _FS_ELAPSED / _FS_REMAINING / _FS_STATE from loaded state.
tg_focus_compute() {
    local now
    now="$(tg_now_epoch)"
    _FS_ELAPSED="$_FS_ACCUM_SEC"
    if (( _FS_SEG_START > 0 )); then
        _FS_STATE="running"
        (( now > _FS_SEG_START )) && _FS_ELAPSED=$(( _FS_ACCUM_SEC + now - _FS_SEG_START ))
    else
        _FS_STATE="paused"
    fi
    _FS_REMAINING=$(( _FS_PLANNED_MIN * 60 - _FS_ELAPSED ))
    (( _FS_REMAINING < 0 )) && _FS_REMAINING=0
    return 0
}

tg_focus_save() {
    local file dir
    file="$(tg_focus_state_file)"
    dir="$(dirname "$file")"
    mkdir -p "$dir"
    local title="${_FS_TASK_TITLE//$'\n'/ }"
    (
        umask 077
        printf 'id=%s\nbackend=%s\ntask_id=%s\ntask_title=%s\nplanned_min=%s\naccum_sec=%s\nseg_start=%s\nstarted_iso=%s\n' \
            "$_FS_ID" "$_FS_BACKEND" "$_FS_TASK_ID" "$title" "$_FS_PLANNED_MIN" \
            "$_FS_ACCUM_SEC" "$_FS_SEG_START" "$_FS_STARTED_ISO" > "$file.tmp"
    ) && mv -f "$file.tmp" "$file"
}

tg_focus_clear() {
    rm -f "$(tg_focus_state_file)"
    _tg_focus_reset_vars
}

_tg_focus_notify() {
    local title="$1" body="$2"
    if declare -F tg_notify_send >/dev/null 2>&1; then
        tg_notify_send "$title" "$body" normal || true
    elif [[ "${TG_NOTIFICATION_ENABLED:-true}" == "true" ]] && command -v notify-send >/dev/null 2>&1; then
        notify-send "Terminal Guardian: $title" "$body" 2>/dev/null || true
    fi
}

# ---------------------------------------------------------------------------
# Lengths and presets
# ---------------------------------------------------------------------------

# Presets as "name:minutes" words. TG_FOCUS_PRESETS may list minutes and/or
# name:minutes pairs separated by spaces or commas, e.g. "25 50 exam:120".
tg_focus_presets() {
    local spec="${TG_FOCUS_PRESETS:-quick:15 pomodoro:25 deep:50 long:90}"
    local item name mins
    for item in ${spec//,/ }; do
        if [[ "$item" =~ ^([A-Za-z][A-Za-z0-9_-]*):([1-9][0-9]*)$ ]]; then
            name="${BASH_REMATCH[1],,}"; mins="${BASH_REMATCH[2]}"
        elif [[ "$item" =~ ^[1-9][0-9]*$ ]]; then
            mins="$item"
            case "$mins" in
                15) name="quick" ;; 25) name="pomodoro" ;; 50) name="deep" ;; 90) name="long" ;;
                *)  name="${mins}m" ;;
            esac
        else
            continue
        fi
        (( mins <= 600 )) && printf '%s:%s\n' "$name" "$mins"
    done
}

# Turn "37", "37m", "1h30", "1h", "pomodoro" into minutes (1-600) on stdout.
tg_focus_resolve_minutes() {
    local input="${1,,}" mins="" line
    input="${input// /}"
    if [[ "$input" =~ ^([0-9]+)m?$ ]]; then
        mins=$(( 10#${BASH_REMATCH[1]} ))
    elif [[ "$input" =~ ^([0-9]+)h(([0-9]+)m?)?$ ]]; then
        mins=$(( 10#${BASH_REMATCH[1]} * 60 + 10#${BASH_REMATCH[3]:-0} ))
    else
        while IFS= read -r line; do
            [[ "${line%%:*}" == "$input" ]] && mins="${line#*:}"
        done < <(tg_focus_presets)
    fi
    if [[ -z "$mins" ]] || (( mins < 1 || mins > 600 )); then
        tg_log_error "Invalid focus length '$1': use 1-600 minutes (e.g. 37, 1h30) or a preset ($(tg_focus_presets | cut -d: -f1 | tr '\n' ' '))."
        return "$TG_EXIT_VALIDATION"
    fi
    printf '%s' "$mins"
}

# ---------------------------------------------------------------------------
# Sound
# ---------------------------------------------------------------------------

# Play a short sound in the background: tg_focus_sound <focus|break>
tg_focus_sound() {
    [[ "${TG_SOUND_ENABLED:-true}" == "true" ]] || return 0
    local kind="${1:-focus}" file="${TG_SOUND_FILE:-}" dir="/usr/share/sounds/freedesktop/stereo"
    if [[ -z "$file" || ! -r "$file" ]]; then
        if [[ "$kind" == "break" ]]; then
            file="$dir/alarm-clock-elapsed.oga"
        else
            file="$dir/complete.oga"
        fi
        [[ -r "$file" ]] || file="$dir/bell.oga"
    fi
    local player
    for player in pw-play paplay canberra-gtk-play; do
        command -v "$player" >/dev/null 2>&1 || continue
        [[ -r "$file" ]] || break
        if [[ "$player" == "canberra-gtk-play" ]]; then
            ( canberra-gtk-play -f "$file" >/dev/null 2>&1 & )
        else
            ( "$player" "$file" >/dev/null 2>&1 & )
        fi
        return 0
    done
    # No player or sound file: ring the terminal bell if we have a terminal.
    if [[ -w /dev/tty ]]; then
        printf '\a' > /dev/tty 2>/dev/null || true
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Breaks (file-backed like sessions: "$TG_STATE_DIR/focus_break")
# ---------------------------------------------------------------------------

tg_break_state_file() {
    printf '%s/focus_break' "${TG_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/terminal-guardian}"
}

# Load the break into _BR_KIND (short|long), _BR_MIN, _BR_START, _BR_REMAINING.
# Returns 1 when there is no break.
tg_break_load() {
    _BR_KIND=""; _BR_MIN=0; _BR_START=0; _BR_REMAINING=0
    local file key val
    file="$(tg_break_state_file)"
    [[ -f "$file" ]] || return 1
    while IFS='=' read -r key val; do
        case "$key" in
            kind)    [[ "$val" == "short" || "$val" == "long" ]] && _BR_KIND="$val" ;;
            minutes) [[ "$val" =~ ^[1-9][0-9]*$ ]] && _BR_MIN="$val" ;;
            start)   [[ "$val" =~ ^[0-9]+$ ]] && _BR_START="$val" ;;
            *) ;;
        esac
    done < "$file"
    if [[ -z "$_BR_KIND" ]] || (( _BR_MIN <= 0 || _BR_START <= 0 )); then
        rm -f "$file"
        return 1
    fi
    local now
    now="$(tg_now_epoch)"
    _BR_REMAINING=$(( _BR_START + _BR_MIN * 60 - now ))
    (( _BR_REMAINING < 0 )) && _BR_REMAINING=0
    return 0
}

#   tg_break_start [minutes] [short|long]
tg_break_start() {
    local kind="${2:-short}" mins="${1:-}"
    if [[ -z "$mins" ]]; then
        if [[ "$kind" == "long" ]]; then mins="${TG_LONG_BREAK_MINUTES:-20}"; else mins="${TG_BREAK_MINUTES:-10}"; fi
    fi
    tg_validate_positive_int "$mins" "break minutes" || return $?
    local file
    file="$(tg_break_state_file)"
    mkdir -p "$(dirname "$file")"
    ( umask 077; printf 'kind=%s\nminutes=%s\nstart=%s\n' "$kind" "$mins" "$(tg_now_epoch)" > "$file.tmp" ) \
        && mv -f "$file.tmp" "$file"
    tg_break_load
}

tg_break_clear() {
    rm -f "$(tg_break_state_file)"
    _BR_KIND=""; _BR_MIN=0; _BR_START=0; _BR_REMAINING=0
}

# End the break if its time is up (notify + sound). Returns 0 when it ended now.
tg_break_check() {
    tg_break_load || return 1
    (( _BR_REMAINING <= 0 )) || return 1
    local kind="$_BR_KIND" mins="$_BR_MIN"
    tg_break_clear
    _BR_LAST_KIND="$kind"
    _tg_focus_notify "Break is over" "Your ${mins}-minute ${kind} break is done. Ready for the next focus session?"
    tg_focus_sound break
    return 0
}

# Completed sessions today (local time), for the long-break rhythm.
_tg_focus_completed_today() {
    tg_db_select "
        SELECT COUNT(*) FROM focus_sessions
        WHERE status = 'completed' AND started_at::date = CURRENT_DATE;" "
        SELECT COUNT(*) FROM focus_sessions
        WHERE status = 'completed' AND date(started_at, 'localtime') = date('now', 'localtime');" 2>/dev/null \
        | head -n 1
}

# Which break comes next after a completed session: prints "short" or "long".
tg_focus_next_break_kind() {
    local every="${TG_LONG_BREAK_EVERY:-4}" done_n
    [[ "$every" =~ ^[1-9][0-9]*$ ]] || every=4
    done_n="$(_tg_focus_completed_today)"
    [[ "$done_n" =~ ^[0-9]+$ ]] || done_n=0
    if (( done_n > 0 && done_n % every == 0 )); then printf 'long'; else printf 'short'; fi
}

# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

_tg_focus_lookup_task_title() {
    local task_id="$1"
    tg_db_select \
        "SELECT title FROM tasks WHERE id = :'tid'::BIGINT LIMIT 1;" \
        "SELECT title FROM tasks WHERE id = ${task_id} LIMIT 1;" \
        -v tid="$task_id"
}

# Begin a session: tg_focus_begin <task_id|""> <minutes>
tg_focus_begin() {
    local task_id="$1" minutes="$2"
    tg_break_clear

    if tg_focus_load; then
        tg_log_error "A focus session is already ${_FS_STATE} (#${_FS_ID:-?}). Stop it first with 'tg focus stop'."
        return "$TG_EXIT_ERROR"
    fi
    tg_validate_positive_int "$minutes" "minutes" || return $?
    if (( minutes > 600 )); then
        tg_log_error "Invalid minutes '$minutes': focus sessions are limited to 600 minutes."
        return "$TG_EXIT_VALIDATION"
    fi

    tg_db_resolve_backend || return $?
    local backend="$_TG_RESOLVED_BACKEND" title="" new_id=""

    if [[ -n "$task_id" ]]; then
        tg_validate_positive_int "$task_id" "task ID" || return $?
        title="$(_tg_focus_lookup_task_title "$task_id")" || return $?
        if [[ -z "$title" ]]; then
            tg_log_error "Task #$task_id not found."
            return "$TG_EXIT_ERROR"
        fi
    fi

    if [[ "$backend" == "sqlite" ]]; then
        new_id="$(
            tg_db_sqlite_query "
                INSERT INTO focus_sessions (task_id, planned_minutes, status)
                VALUES (${task_id:-NULL}, ${minutes}, 'running');
                SELECT last_insert_rowid();
            " -noheader
        )" || return $?
    else
        new_id="$(
            tg_db_query "
                INSERT INTO focus_sessions (task_id, planned_minutes, status)
                VALUES (NULLIF(:'task_id', '')::BIGINT, :'mins'::INTEGER, 'running')
                RETURNING id;
            " -t -A -v task_id="$task_id" -v mins="$minutes"
        )" || return $?
    fi

    _FS_ID="$(tg_trim "$new_id")"
    _FS_BACKEND="$backend"
    _FS_TASK_ID="$task_id"
    _FS_TASK_TITLE="$title"
    _FS_PLANNED_MIN="$minutes"
    _FS_ACCUM_SEC=0
    _FS_SEG_START="$(tg_now_epoch)"
    _FS_STARTED_ISO="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    tg_focus_save || return "$TG_EXIT_ERROR"
    tg_focus_compute
}

tg_focus_pause() {
    tg_focus_load || { tg_log_error "No active focus session."; return "$TG_EXIT_ERROR"; }
    if [[ "$_FS_STATE" == "paused" ]]; then
        tg_log_error "Focus session is already paused."
        return "$TG_EXIT_ERROR"
    fi
    _FS_ACCUM_SEC="$_FS_ELAPSED"
    _FS_SEG_START=0
    tg_focus_save || return "$TG_EXIT_ERROR"
    tg_focus_compute
}

tg_focus_resume() {
    tg_focus_load || { tg_log_error "No active focus session."; return "$TG_EXIT_ERROR"; }
    if [[ "$_FS_STATE" == "running" ]]; then
        tg_log_error "Focus session is already running."
        return "$TG_EXIT_ERROR"
    fi
    _FS_SEG_START="$(tg_now_epoch)"
    tg_focus_save || return "$TG_EXIT_ERROR"
    tg_focus_compute
}

# Finish the active session with a status (completed|interrupted|cancelled).
tg_focus_end() {
    local final_status="$1" notes="${2:-}"
    tg_focus_load || { tg_log_error "No active focus session."; return "$TG_EXIT_ERROR"; }

    local actual="$_FS_ELAPSED"
    (( actual > _FS_PLANNED_MIN * 60 )) && actual=$(( _FS_PLANNED_MIN * 60 ))

    local ok="false"
    if [[ -n "$_FS_ID" && "$_FS_BACKEND" == "sqlite" ]]; then
        tg_db_sqlite_query "
            UPDATE focus_sessions
            SET ended_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now'),
                actual_seconds = ${actual},
                status = $(tg_sqlite_quote "$final_status"),
                notes = $(tg_sqlite_nullable "$notes")
            WHERE id = ${_FS_ID};
        " >/dev/null && ok="true"
    elif [[ -n "$_FS_ID" && "$_FS_BACKEND" == "postgres" ]]; then
        tg_db_query "
            UPDATE focus_sessions
            SET ended_at = NOW(),
                actual_seconds = :'actual'::INTEGER,
                status = :'final_status',
                notes = NULLIF(:'notes', '')
            WHERE id = :'sid'::BIGINT;
        " -v sid="$_FS_ID" -v actual="$actual" -v final_status="$final_status" -v notes="$notes" \
            >/dev/null 2>&1 && ok="true"
    fi

    if [[ "$ok" != "true" ]]; then
        # Original backend unavailable: record the whole session locally so it syncs later.
        tg_log_warn "Could not update focus session #${_FS_ID:-?} on ${_FS_BACKEND:-unknown}; recording it in local SQLite."
        tg_db_sqlite_query "
            INSERT INTO focus_sessions (task_id, started_at, ended_at, planned_minutes, actual_seconds, status, notes)
            VALUES (
                NULL,
                $(tg_sqlite_quote "${_FS_STARTED_ISO:-$(date -u '+%Y-%m-%dT%H:%M:%SZ')}"),
                strftime('%Y-%m-%dT%H:%M:%SZ', 'now'),
                ${_FS_PLANNED_MIN}, ${actual},
                $(tg_sqlite_quote "$final_status"),
                $(tg_sqlite_nullable "${notes:-${_FS_TASK_TITLE:+Task: $_FS_TASK_TITLE}}")
            );
        " >/dev/null || return $?
    fi

    _FS_ELAPSED="$actual"
    local summary_title="$_FS_TASK_TITLE" summary_elapsed="$actual"
    rm -f "$(tg_focus_state_file)"
    _FS_LAST_TITLE="$summary_title"
    _FS_LAST_ELAPSED="$summary_elapsed"
    _FS_LAST_STATUS="$final_status"
}

# Complete the session if its planned time has elapsed. Returns 0 when it did.
tg_focus_autocomplete() {
    tg_focus_load || return 1
    [[ "$_FS_STATE" == "running" ]] || return 1
    (( _FS_REMAINING <= 0 )) || return 1

    tg_focus_end "completed" || return 1
    local kind brk
    kind="$(tg_focus_next_break_kind)"
    if [[ "$kind" == "long" ]]; then brk="${TG_LONG_BREAK_MINUTES:-20}"; else brk="${TG_BREAK_MINUTES:-10}"; fi
    _FS_LAST_BREAK_KIND="$kind"
    _FS_LAST_BREAK_MIN="$brk"
    local tail="Take a ${brk}-minute ${kind} break."
    if [[ "${TG_AUTO_BREAK:-true}" == "true" ]]; then
        tg_break_start "$brk" "$kind" >/dev/null 2>&1 || true
        tail="Your ${brk}-minute ${kind} break has started."
    fi
    _tg_focus_notify "Focus complete" "Great work${_FS_LAST_TITLE:+ on \"$_FS_LAST_TITLE\"}: $(tg_format_duration "$_FS_LAST_ELAPSED") focused. ${tail}"
    tg_focus_sound focus
    return 0
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

_tg_focus_print_status() {
    tg_cli_colors
    local mm ss state_col
    mm=$(( _FS_REMAINING / 60 )); ss=$(( _FS_REMAINING % 60 ))
    state_col="$C_GREEN"
    [[ "$_FS_STATE" == "paused" ]] && state_col="$C_YELLOW"
    local pct=0
    (( _FS_PLANNED_MIN > 0 )) && pct=$(( 100 * _FS_ELAPSED / (_FS_PLANNED_MIN * 60) ))
    (( pct > 100 )) && pct=100

    printf 'Focus session #%s  %s%s%s\n' "${_FS_ID:-?}" "$state_col" "${_FS_STATE^^}" "$C_RST"
    tg_print_hr
    printf 'Task:       %s\n' "${_FS_TASK_TITLE:-(no task)}${_FS_TASK_ID:+ (#$_FS_TASK_ID)}"
    printf 'Remaining:  %s%02d:%02d%s of %s min\n' "$C_BOLD" "$mm" "$ss" "$C_RST" "$_FS_PLANNED_MIN"
    printf 'Progress:   %s %d%%\n' "$(tg_bar "$pct" 30)" "$pct"
    printf 'Focused:    %s\n' "$(tg_format_duration "$_FS_ELAPSED")"
}

tg_focus_watch() {
    tg_focus_load || { tg_log_error "No active focus session."; return "$TG_EXIT_ERROR"; }
    tg_cli_colors
    local interrupted="false"
    trap 'interrupted="true"' INT
    printf 'Watching focus session #%s (Ctrl+C to stop watching; the session keeps running)\n' "$_FS_ID"
    while [[ "$interrupted" != "true" ]]; do
        if tg_focus_autocomplete; then
            printf '\r\033[K%sFocus session complete!%s %s focused.\n' \
                "$C_GREEN" "$C_RST" "$(tg_format_duration "$_FS_LAST_ELAPSED")"
            if tg_break_load; then
                printf '%s-minute %s break started (Ctrl+C to stop watching).\n' "$_BR_MIN" "$_BR_KIND"
                while [[ "$interrupted" != "true" ]]; do
                    if tg_break_check; then
                        printf '\r\033[K%sBreak is over.%s Start the next session: tg focus start\n' "$C_GREEN" "$C_RST"
                        break
                    fi
                    tg_break_load || break
                    printf '\r\033[K  BREAK  %02d:%02d remaining' $(( _BR_REMAINING / 60 )) $(( _BR_REMAINING % 60 ))
                    sleep 1 || true
                done
            else
                printf 'Take a %s-minute break.\n' "${_FS_LAST_BREAK_MIN:-${TG_BREAK_MINUTES:-10}}"
            fi
            break
        fi
        tg_focus_load || { printf '\r\033[KSession ended elsewhere.\n'; break; }
        printf '\r\033[K  %s  %02d:%02d remaining  %s' "${_FS_STATE^^}" \
            $(( _FS_REMAINING / 60 )) $(( _FS_REMAINING % 60 )) \
            "$(tg_bar $(( 100 * _FS_ELAPSED / (_FS_PLANNED_MIN * 60) )) 30)"
        sleep 1 || true
    done
    trap - INT
    [[ "$interrupted" == "true" ]] && printf '\nStopped watching. Session is still %s.\n' "$_FS_STATE"
    return 0
}

tg_focus_start_cmd() {
    local task_id="" minutes="${TG_FOCUS_MINUTES:-50}" watch="false"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help) tg_focus_usage; return "$TG_EXIT_OK" ;;
            -t|--task)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires a task ID."; return "$TG_EXIT_USAGE"; }
                task_id="$2"; shift 2 ;;
            -m|--minutes|-p|--preset)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires minutes or a preset name."; return "$TG_EXIT_USAGE"; }
                minutes="$(tg_focus_resolve_minutes "$2")" || return $?
                shift 2 ;;
            -w|--watch) watch="true"; shift ;;
            -*) tg_log_error "Unknown option for focus start: $1"; return "$TG_EXIT_USAGE" ;;
            *)
                if [[ -z "$task_id" ]]; then task_id="$1"; shift
                else tg_log_error "Unexpected argument: $1"; return "$TG_EXIT_USAGE"; fi
                ;;
        esac
    done

    tg_focus_begin "$task_id" "$minutes" || return $?
    printf 'Started focus session #%s: %s min%s.\n' "$_FS_ID" "$_FS_PLANNED_MIN" \
        "${_FS_TASK_TITLE:+ on \"$_FS_TASK_TITLE\"}"
    if [[ "$watch" == "true" ]]; then
        tg_focus_watch
    else
        printf "Run 'tg focus status' to check progress or 'tg focus watch' for a live countdown.\n"
    fi
}

tg_focus_stop_cmd() {
    local cancel="false" notes=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help) tg_focus_usage; return "$TG_EXIT_OK" ;;
            --cancel) cancel="true"; shift ;;
            -n|--note|--notes)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires text."; return "$TG_EXIT_USAGE"; }
                notes="$2"; shift 2 ;;
            *) tg_log_error "Unknown option for focus stop: $1"; return "$TG_EXIT_USAGE" ;;
        esac
    done

    tg_focus_load || { tg_log_error "No active focus session."; return "$TG_EXIT_ERROR"; }
    local status="interrupted"
    if [[ "$cancel" == "true" ]]; then
        status="cancelled"
    elif (( _FS_REMAINING <= 0 )); then
        status="completed"
    fi
    tg_focus_end "$status" "$notes" || return $?
    printf 'Focus session %s: %s focused%s.\n' "$status" "$(tg_format_duration "$_FS_LAST_ELAPSED")" \
        "${_FS_LAST_TITLE:+ on \"$_FS_LAST_TITLE\"}"
}

tg_focus_history() {
    local limit=10 task_id=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help) tg_focus_usage; return "$TG_EXIT_OK" ;;
            -n|--limit)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires a number."; return "$TG_EXIT_USAGE"; }
                tg_validate_positive_int "$2" "limit" || return $?
                limit="$2"; shift 2 ;;
            -t|--task)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires a task ID."; return "$TG_EXIT_USAGE"; }
                tg_validate_positive_int "$2" "task ID" || return $?
                task_id="$2"; shift 2 ;;
            *) tg_log_error "Unknown option for focus history: $1"; return "$TG_EXIT_USAGE" ;;
        esac
    done

    tg_db_resolve_backend || return $?
    local sq_filter="1=1"
    [[ -n "$task_id" ]] && sq_filter="f.task_id = ${task_id}"

    local rows
    rows="$(
        tg_db_select "
            SELECT f.id,
                   TO_CHAR(f.started_at, 'YYYY-MM-DD HH24:MI'),
                   COALESCE(t.title, '(no task)'),
                   f.planned_minutes,
                   COALESCE(f.actual_seconds, 0),
                   f.status
            FROM focus_sessions f
            LEFT JOIN tasks t ON t.id = f.task_id
            WHERE (:'task_id' = '' OR f.task_id = NULLIF(:'task_id', '')::BIGINT)
            ORDER BY f.started_at DESC
            LIMIT :'lim'::INTEGER;
        " "
            SELECT f.id,
                   strftime('%Y-%m-%d %H:%M', f.started_at, 'localtime'),
                   COALESCE(t.title, '(no task)'),
                   f.planned_minutes,
                   COALESCE(f.actual_seconds, 0),
                   f.status
            FROM focus_sessions f
            LEFT JOIN tasks t ON t.id = f.task_id
            WHERE ${sq_filter}
            ORDER BY f.started_at DESC
            LIMIT ${limit};
        " -v task_id="$task_id" -v lim="$limit"
    )" || return $?

    if [[ -z "$rows" ]]; then
        printf 'No focus sessions recorded yet. Start one with: tg focus start --minutes 25\n'
        return 0
    fi

    printf '%-5s %-16s %-34s %6s %9s %-11s\n' "ID" "STARTED" "TASK" "PLAN" "FOCUSED" "STATUS"
    local id started title plan secs status total=0 count=0 completed=0
    while IFS=$'\x1f' read -r id started title plan secs status; do
        [[ -z "$id" ]] && continue
        [[ "$status" == "running" ]] && tg_focus_load && [[ "$_FS_ID" == "$id" ]] && secs="$_FS_ELAPSED"
        printf '%-5s %-16s %-34.34s %5sm %9s %-11s\n' "$id" "$started" "$title" "$plan" "$(tg_format_duration "$secs")" "$status"
        total=$(( total + secs )); count=$(( count + 1 ))
        [[ "$status" == "completed" ]] && completed=$(( completed + 1 ))
    done <<< "$rows"
    tg_print_hr
    printf 'Shown: %d session(s), %d completed, %s focused in total.\n' "$count" "$completed" "$(tg_format_duration "$total")"
}

tg_focus_cmd() {
    local subcmd="${1:-status}"
    shift || true

    case "$subcmd" in
        -h|--help|help)
            tg_focus_usage
            ;;
        start)
            tg_focus_start_cmd "$@"
            ;;
        status)
            if tg_focus_autocomplete; then
                printf 'Focus session completed: %s focused%s. %s-minute %s break.\n' \
                    "$(tg_format_duration "$_FS_LAST_ELAPSED")" "${_FS_LAST_TITLE:+ on \"$_FS_LAST_TITLE\"}" \
                    "${_FS_LAST_BREAK_MIN:-${TG_BREAK_MINUTES:-10}}" "${_FS_LAST_BREAK_KIND:-short}"
            elif tg_focus_load; then
                _tg_focus_print_status
            elif tg_break_check; then
                printf 'Break is over. Start the next session: tg focus start\n'
            elif tg_break_load; then
                printf 'On a %s break: %02d:%02d left of %s min. End it with: tg focus skip\n' \
                    "$_BR_KIND" $(( _BR_REMAINING / 60 )) $(( _BR_REMAINING % 60 )) "$_BR_MIN"
            else
                printf 'No active focus session. Start one with: tg focus start [--task <id>] [--minutes <n>]\n'
            fi
            ;;
        watch)
            tg_focus_watch
            ;;
        pause)
            tg_focus_pause || return $?
            printf 'Paused focus session #%s with %02d:%02d remaining.\n' "$_FS_ID" $(( _FS_REMAINING / 60 )) $(( _FS_REMAINING % 60 ))
            ;;
        resume)
            tg_focus_resume || return $?
            printf 'Resumed focus session #%s: %02d:%02d remaining.\n' "$_FS_ID" $(( _FS_REMAINING / 60 )) $(( _FS_REMAINING % 60 ))
            ;;
        stop)
            tg_focus_stop_cmd "$@"
            ;;
        history|log)
            tg_focus_history "$@"
            ;;
        break)
            local bmin="" bkind="short"
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    -m|--minutes)
                        [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires minutes."; return "$TG_EXIT_USAGE"; }
                        bmin="$(tg_focus_resolve_minutes "$2")" || return $?
                        shift 2 ;;
                    -l|--long) bkind="long"; shift ;;
                    *) tg_log_error "Unknown option for focus break: $1"; return "$TG_EXIT_USAGE" ;;
                esac
            done
            if tg_focus_load; then
                tg_log_error "A focus session is active; stop it first (tg focus stop)."
                return "$TG_EXIT_ERROR"
            fi
            tg_break_start "$bmin" "$bkind" || return $?
            printf 'Started a %s-minute %s break.\n' "$_BR_MIN" "$_BR_KIND"
            ;;
        skip|skip-break)
            if tg_break_load; then
                tg_break_clear
                printf 'Break ended.\n'
            else
                printf 'No break is running.\n'
            fi
            ;;
        presets)
            local pl
            while IFS= read -r pl; do
                printf '  %-10s %4s min\n' "${pl%%:*}" "${pl#*:}"
            done < <(tg_focus_presets)
            printf 'Default: %s min (TG_FOCUS_MINUTES). Use: tg focus start --preset <name> or --minutes <n>\n' "${TG_FOCUS_MINUTES:-50}"
            ;;
        *)
            tg_log_error "Unknown focus subcommand: $subcmd"
            tg_focus_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
