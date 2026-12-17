#!/usr/bin/env bash
# Personal daily diary: one entry per day with a 1-10 mood score.
# Entries live in the diary_entries table (SQLite or PostgreSQL) and are
# written in the user's own text editor.
# Needs productivity/calendar.sh for the pure-bash date math.

if [[ -n "${_TG_PRODUCTIVITY_DIARY_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_DIARY_LOADED=1

# Newlines inside a body travel through query output as this marker, so every
# entry stays on one row. (A text marker, because newer sqlite3 versions print
# control bytes as ^X.)
readonly TG_DIARY_NL='__TG_NL__'

tg_diary_usage() {
    cat <<'EOF'
Usage: tg diary [subcommand] [args]

Your personal daily diary: one page per day and a mood score from 1 to 10.

Subcommands:
  write [DATE] [--mood N]    Write or edit a day's page in your text editor (default: today)
  add "text" [--date D] [--mood N]
                             Add a line to a day's page without opening the editor
  mood N [--date D]          Set how the day felt, 1 (awful) to 10 (great)
  show [DATE]                Read one day's page (default: today)
  list [--limit N] [--month YYYY-MM]
                             List your entries, newest first
  search TEXT                Find entries that contain TEXT
  stats [--days N]           Mood summary and writing streak (default: last 30 days)
  delete DATE [-y|--yes]     Delete a day's page
  export [-o FILE]           Save every entry to one Markdown file
  remind [HH:MM|off]         Get a desktop reminder at that time if today's page is empty

DATE is YYYY-MM-DD, "today", "yesterday" or anything 'date -d' accepts
("2 days ago", "last friday").

The editor is $VISUAL, then $EDITOR, then nano, vim or vi.

Mood scale: 1-2 awful, 3-4 bad, 5-6 okay, 7-8 good, 9-10 great.
EOF
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Normalize a date argument to YYYY-MM-DD:  tg_diary_resolve_date <var> <text>
tg_diary_resolve_date() {
    local -n _dr_out=$1
    local text="${2:-today}" norm
    if [[ "$text" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
        norm="$(date -d "$text" +%F 2>/dev/null)" || norm=""
        if [[ "$norm" != "$text" ]]; then
            tg_log_error "Invalid date: $text"
            return "$TG_EXIT_VALIDATION"
        fi
    else
        norm="$(date -d "$text" +%F 2>/dev/null)" || norm=""
        if [[ ! "$norm" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
            tg_log_error "Invalid date: $text (use YYYY-MM-DD, today, yesterday, '2 days ago')"
            return "$TG_EXIT_VALIDATION"
        fi
    fi
    _dr_out="$norm"
}

tg_diary_validate_mood() {
    local m="$1"
    if [[ ! "$m" =~ ^([1-9]|10)$ ]]; then
        tg_log_error "Mood must be a whole number from 1 (awful) to 10 (great): '$m'"
        return "$TG_EXIT_VALIDATION"
    fi
}

# Mood word for a 1-10 score.
tg_diary_mood_label() {
    local -n _ml_out=$1
    case "${2:-}" in
        9|10) _ml_out="great" ;;
        7|8)  _ml_out="good" ;;
        5|6)  _ml_out="okay" ;;
        3|4)  _ml_out="bad" ;;
        1|2)  _ml_out="awful" ;;
        *)    _ml_out="" ;;
    esac
}

# Ten dots, filled up to the score: tg_diary_mood_dots <var> <mood>
tg_diary_mood_dots() {
    local -n _md_out=$1
    local m="${2:-0}" i
    _md_out=""
    [[ "$m" =~ ^[0-9]+$ ]] || m=0
    for (( i = 1; i <= 10; i++ )); do
        if (( i <= m )); then _md_out+="●"; else _md_out+="○"; fi
    done
}

# Body text as stored: no NUL-ish separators, no trailing blank lines.
_tg_diary_clean_body() {
    local -n _cb_out=$1
    local b="$2"
    b="${b//$'\r'/}"
    b="${b//$'\x1f'/ }"
    b="${b//$TG_DIARY_NL/ }"
    while [[ "$b" == *$'\n' || "$b" == *' ' ]]; do b="${b%?}"; done
    while [[ "$b" == $'\n'* ]]; do b="${b#?}"; done
    _cb_out="$b"
}

# ---------------------------------------------------------------------------
# Data access (dual backend)
# ---------------------------------------------------------------------------

# Rows: date \x1f mood \x1f body (newlines as __TG_NL__) \x1f updated HH:MM
#   tg_diary_rows [limit] [search] [month YYYY-MM] [order asc|desc]
tg_diary_rows() {
    local limit="${1:-365}" search="${2:-}" month="${3:-}" order="${4:-desc}"
    [[ "$limit" =~ ^[0-9]+$ ]] || limit=365
    [[ -z "$month" || "$month" =~ ^[0-9]{4}-[0-9]{2}$ ]] || { tg_log_error "Invalid month: $month (expected YYYY-MM)"; return "$TG_EXIT_USAGE"; }
    [[ "$order" == "asc" ]] || order="desc"
    local sq_search sq_where="1=1"
    if [[ -n "$search" ]]; then
        sq_search="$(tg_sqlite_quote "$search")"
        sq_where="instr(lower(body), lower(${sq_search})) > 0"
    fi
    [[ -n "$month" ]] && sq_where+=" AND entry_date LIKE '${month}-%'"
    tg_db_select "
SELECT TO_CHAR(entry_date, 'YYYY-MM-DD'), COALESCE(mood::TEXT, ''),
       REPLACE(REPLACE(REPLACE(body, E'\\r', ''), E'\\x1f', ' '), E'\\n', '__TG_NL__'),
       TO_CHAR(updated_at, 'HH24:MI')
FROM diary_entries
WHERE (:'q' = '' OR position(lower(:'q') in lower(body)) > 0)
  AND (:'m' = '' OR TO_CHAR(entry_date, 'YYYY-MM') = :'m')
ORDER BY entry_date ${order}
LIMIT ${limit};" "
SELECT entry_date, COALESCE(CAST(mood AS TEXT), ''),
       REPLACE(REPLACE(REPLACE(body, char(13), ''), char(31), ' '), char(10), '__TG_NL__'),
       strftime('%H:%M', updated_at, 'localtime')
FROM diary_entries
WHERE ${sq_where}
ORDER BY entry_date ${order}
LIMIT ${limit};" -v q="$search" -v m="$month"
}

# One day's row (same format as tg_diary_rows), empty when there is none.
tg_diary_get() {
    local day="$1"
    [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return "$TG_EXIT_VALIDATION"
    tg_db_select "
SELECT TO_CHAR(entry_date, 'YYYY-MM-DD'), COALESCE(mood::TEXT, ''),
       REPLACE(REPLACE(REPLACE(body, E'\\r', ''), E'\\x1f', ' '), E'\\n', '__TG_NL__'),
       TO_CHAR(updated_at, 'HH24:MI')
FROM diary_entries WHERE entry_date = :'d'::DATE;" "
SELECT entry_date, COALESCE(CAST(mood AS TEXT), ''),
       REPLACE(REPLACE(REPLACE(body, char(13), ''), char(31), ' '), char(10), '__TG_NL__'),
       strftime('%H:%M', updated_at, 'localtime')
FROM diary_entries WHERE entry_date = '${day}';" -v d="$day"
}

# Moods of one month for the calendar: date \x1f mood \x1f has_text(0/1)
tg_diary_month_moods() {
    local month="$1"
    [[ "$month" =~ ^[0-9]{4}-[0-9]{2}$ ]] || return "$TG_EXIT_USAGE"
    tg_db_select "
SELECT TO_CHAR(entry_date, 'YYYY-MM-DD'), COALESCE(mood::TEXT, ''),
       CASE WHEN body <> '' THEN '1' ELSE '0' END,
       split_part(REPLACE(body, E'\\r', ''), E'\\n', 1)
FROM diary_entries WHERE TO_CHAR(entry_date, 'YYYY-MM') = :'m' ORDER BY entry_date;" "
SELECT entry_date, COALESCE(CAST(mood AS TEXT), ''),
       CASE WHEN body <> '' THEN '1' ELSE '0' END,
       CASE WHEN instr(body, char(10)) > 0 THEN substr(body, 1, instr(body, char(10)) - 1) ELSE body END
FROM diary_entries WHERE entry_date LIKE '${month}-%' ORDER BY entry_date;" -v m="$month"
}

# Insert or update a day.
#   tg_diary_save <date> <mood or ""> <body> [keep_body=false]
# An empty mood keeps the stored one; keep_body=true only changes the mood.
tg_diary_save() {
    local day="$1" mood="${2:-}" body="${3:-}" keep_body="${4:-false}"
    [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { tg_log_error "Invalid date: $day"; return "$TG_EXIT_VALIDATION"; }
    if [[ -n "$mood" ]]; then
        tg_diary_validate_mood "$mood" || return $?
    fi
    _tg_diary_clean_body body "$body"

    tg_db_resolve_backend || return $?
    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
        local sq_mood="NULL" sq_body body_set="excluded.body"
        [[ -n "$mood" ]] && sq_mood="$mood"
        sq_body="$(tg_sqlite_quote "$body")"
        [[ "$keep_body" == "true" ]] && body_set="diary_entries.body"
        tg_db_sqlite_query "
INSERT INTO diary_entries (entry_date, mood, body) VALUES ('${day}', ${sq_mood}, ${sq_body})
ON CONFLICT(entry_date) DO UPDATE SET
    mood = COALESCE(excluded.mood, diary_entries.mood),
    body = ${body_set},
    updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now'),
    synced_at = NULL;" >/dev/null
    else
        local pg_body_set="EXCLUDED.body"
        [[ "$keep_body" == "true" ]] && pg_body_set="diary_entries.body"
        tg_db_query "
INSERT INTO diary_entries (entry_date, mood, body)
VALUES (:'d'::DATE, NULLIF(:'mood', '')::SMALLINT, :'body')
ON CONFLICT (entry_date) DO UPDATE SET
    mood = COALESCE(EXCLUDED.mood, diary_entries.mood),
    body = ${pg_body_set},
    updated_at = NOW();" -v d="$day" -v mood="$mood" -v body="$body" >/dev/null
    fi
}

tg_diary_remove() {
    local day="$1"
    [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return "$TG_EXIT_VALIDATION"
    tg_db_resolve_backend || return $?
    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
        tg_db_sqlite_query "DELETE FROM diary_entries WHERE entry_date = '${day}';" >/dev/null
    else
        tg_db_query "DELETE FROM diary_entries WHERE entry_date = :'d'::DATE;" -v d="$day" >/dev/null
    fi
}

# ---------------------------------------------------------------------------
# Stats
# ---------------------------------------------------------------------------

# Fill the _DS_* globals from every entry:
#   _DS_DAYS window, _DS_ENTRIES / _DS_RATED entries in it, _DS_AVG10 average
#   mood x10, _DS_GREAT.._DS_AWFUL counts, _DS_STREAK current run of days
#   written (ending today or yesterday), _DS_BEST longest run, _DS_TOTAL all
#   entries, _DS_SPARK mood per day for the last 14 days (oldest first).
tg_diary_compute_stats() {
    local days="${1:-30}" rows="${2-__load__}"
    [[ "$days" =~ ^[1-9][0-9]*$ ]] || days=30
    if [[ "$rows" == "__load__" ]]; then
        rows="$(tg_diary_rows 100000 "" "" asc)" || return $?
    fi
    _DS_DAYS=$days; _DS_ENTRIES=0; _DS_RATED=0; _DS_AVG10=0
    _DS_GREAT=0; _DS_GOOD=0; _DS_OKAY=0; _DS_BAD=0; _DS_AWFUL=0
    _DS_STREAK=0; _DS_BEST=0; _DS_TOTAL=0; _DS_SPARK=""

    local ty tm td today
    printf -v ty '%(%Y)T' -1; printf -v tm '%(%m)T' -1; printf -v td '%(%d)T' -1
    _tg_cal_to_days today "$((10#$ty))" "$((10#$tm))" "$((10#$td))"

    local line ds mood _b _u n prev=-999 run=0 sum=0
    local -A mood_at=() written=()
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        IFS=$'\x1f' read -r ds mood _b _u <<< "$line"
        [[ "$ds" =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]] || continue
        _tg_cal_to_days n "$((10#${BASH_REMATCH[1]}))" "$((10#${BASH_REMATCH[2]}))" "$((10#${BASH_REMATCH[3]}))"
        _DS_TOTAL=$(( _DS_TOTAL + 1 ))
        written[$n]=1
        [[ -n "$mood" ]] && mood_at[$n]="$mood"
        if (( n == prev + 1 )); then run=$(( run + 1 )); else run=1; fi
        prev=$n
        (( run > _DS_BEST )) && _DS_BEST=$run
        if (( n > today - days && n <= today )); then
            _DS_ENTRIES=$(( _DS_ENTRIES + 1 ))
            if [[ -n "$mood" ]]; then
                _DS_RATED=$(( _DS_RATED + 1 ))
                sum=$(( sum + mood ))
                case "$mood" in
                    9|10) _DS_GREAT=$(( _DS_GREAT + 1 )) ;;
                    7|8)  _DS_GOOD=$(( _DS_GOOD + 1 )) ;;
                    5|6)  _DS_OKAY=$(( _DS_OKAY + 1 )) ;;
                    3|4)  _DS_BAD=$(( _DS_BAD + 1 )) ;;
                    *)    _DS_AWFUL=$(( _DS_AWFUL + 1 )) ;;
                esac
            fi
        fi
    done <<< "$rows"
    (( _DS_RATED > 0 )) && _DS_AVG10=$(( (sum * 10 + _DS_RATED / 2) / _DS_RATED ))

    local start=$today
    [[ -z "${written[$today]:-}" ]] && start=$(( today - 1 ))
    while [[ -n "${written[$start]:-}" ]]; do
        _DS_STREAK=$(( _DS_STREAK + 1 ))
        start=$(( start - 1 ))
    done

    local -a ticks=(▁ ▂ ▃ ▄ ▅ ▆ ▇ █)
    local i m
    for (( i = 13; i >= 0; i-- )); do
        m="${mood_at[$(( today - i ))]:-}"
        if [[ -n "$m" ]]; then
            _DS_SPARK+="${ticks[(m - 1) * 7 / 9]}"
        else
            _DS_SPARK+="·"
        fi
    done
    return 0
}

# ---------------------------------------------------------------------------
# Editor
# ---------------------------------------------------------------------------

# Command words of the editor to use, into the named array.
tg_diary_editor() {
    local -n _ed_out=$1
    local ed="${VISUAL:-${EDITOR:-}}"
    if [[ -z "$ed" ]]; then
        local c
        for c in nano vim vi; do
            if command -v "$c" >/dev/null 2>&1; then ed="$c"; break; fi
        done
    fi
    if [[ -z "$ed" ]]; then
        tg_log_error "No text editor found. Install nano or set EDITOR (e.g. export EDITOR=nano)."
        return "$TG_EXIT_DEPENDENCY"
    fi
    read -r -a _ed_out <<< "$ed"
}

# Open a day's page in the editor and save what was written.
#   tg_diary_edit <date>
# Sets _TG_DIARY_EDIT_RESULT to saved | unchanged | empty, and
# _TG_DIARY_EDIT_MOOD to the day's stored mood (may be empty).
tg_diary_edit() {
    local day="$1"
    _TG_DIARY_EDIT_RESULT="unchanged"
    _TG_DIARY_EDIT_MOOD=""
    local -a editor=()
    tg_diary_editor editor || return $?

    local row old_body="" _d _u
    row="$(tg_diary_get "$day")" || return $?
    if [[ -n "$row" ]]; then
        IFS=$'\x1f' read -r _d _TG_DIARY_EDIT_MOOD old_body _u <<< "$row"
        old_body="${old_body//$TG_DIARY_NL/$'\n'}"
    fi

    local tmp_dir="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}" tmp
    [[ -d "$tmp_dir" && -w "$tmp_dir" ]] || tmp_dir="/tmp"
    tmp="$(umask 077 && mktemp "$tmp_dir/tg-diary-${day}-XXXXXX.md")" || {
        tg_log_error "Could not create a temporary file for the editor."
        return "$TG_EXIT_ERROR"
    }
    [[ -n "$old_body" ]] && printf '%s\n' "$old_body" > "$tmp"

    local rc=0
    if { : </dev/tty; } 2>/dev/null; then
        "${editor[@]}" "$tmp" </dev/tty >/dev/tty || rc=$?
    else
        "${editor[@]}" "$tmp" || rc=$?
    fi
    local new_body=""
    [[ -f "$tmp" ]] && new_body="$(<"$tmp")"
    rm -f "$tmp"
    if (( rc != 0 )); then
        tg_log_error "Editor '${editor[0]}' exited with an error; nothing was saved."
        return "$TG_EXIT_ERROR"
    fi

    _tg_diary_clean_body new_body "$new_body"
    _tg_diary_clean_body old_body "$old_body"
    if [[ "$new_body" == "$old_body" ]]; then
        _TG_DIARY_EDIT_RESULT="unchanged"
        return 0
    fi
    if [[ -z "${new_body//[[:space:]]/}" ]]; then
        # Never wipe a page just because the editor was emptied.
        _TG_DIARY_EDIT_RESULT="empty"
        return 0
    fi
    tg_diary_save "$day" "" "$new_body" || return $?
    _TG_DIARY_EDIT_RESULT="saved"
}

# ---------------------------------------------------------------------------
# Evening reminder
# ---------------------------------------------------------------------------

# Validate a reminder time: tg_diary_valid_time <HH:MM>
tg_diary_valid_time() {
    [[ "$1" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]
}

tg_diary_remind_state_file() {
    printf '%s/diary_reminded' "${TG_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/terminal-guardian}"
}

# Send the diary reminder when it is due: the time TG_DIARY_REMIND_AT has
# passed, today's page has no text yet and no reminder went out today.
# Returns 0 when a reminder was sent, 1 otherwise.
#   tg_diary_remind_check [now HH:MM, default: the current time]
tg_diary_remind_check() {
    local at="${TG_DIARY_REMIND_AT:-}" now="${1:-}" today state last=""
    [[ -z "$at" || "$at" == "off" ]] && return 1
    if ! tg_diary_valid_time "$at"; then
        tg_log_warn "Ignoring TG_DIARY_REMIND_AT='$at': expected HH:MM (24-hour), e.g. 22:00."
        return 1
    fi
    [[ -n "$now" ]] || printf -v now '%(%H:%M)T' -1
    [[ "$now" < "$at" ]] && return 1
    printf -v today '%(%Y-%m-%d)T' -1
    state="$(tg_diary_remind_state_file)"
    [[ -f "$state" ]] && last="$(<"$state")"
    [[ "$last" == "$today" ]] && return 1

    local row _d _m body=""
    row="$(tg_diary_get "$today" 2>/dev/null)" || return 1
    [[ -n "$row" ]] && IFS=$'\x1f' read -r _d _m body _ <<< "$row"
    [[ -n "${body//[[:space:]]/}" ]] && return 1

    if declare -F tg_notify_send >/dev/null 2>&1; then
        tg_notify_send "Time for your diary" \
            "How was today? Write a few lines and rate it 1-10: run 'tg diary write' or press w in the dashboard." normal || true
    fi
    mkdir -p "${state%/*}" 2>/dev/null || true
    printf '%s\n' "$today" > "$state" 2>/dev/null || true
    tg_log_info "Diary reminder sent for $today."
    return 0
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

_tg_diary_print_entry() {
    local row="$1" ds mood body upd label dots wd
    IFS=$'\x1f' read -r ds mood body upd <<< "$row"
    wd="$(date -d "$ds" '+%A, %-d %B %Y' 2>/dev/null || printf '%s' "$ds")"
    printf '%s%s%s\n' "$C_BOLD" "$wd" "$C_RST"
    if [[ -n "$mood" ]]; then
        tg_diary_mood_label label "$mood"
        tg_diary_mood_dots dots "$mood"
        printf 'Mood: %s %s/10 (%s)\n' "$dots" "$mood" "$label"
    else
        printf '%sMood: not set (tg diary mood N --date %s)%s\n' "$C_DIM" "$ds" "$C_RST"
    fi
    printf '\n'
    if [[ -n "$body" ]]; then
        printf '%s\n' "${body//$TG_DIARY_NL/$'\n'}"
    else
        printf '%s(no text yet)%s\n' "$C_DIM" "$C_RST"
    fi
}

_tg_diary_ask_mood() {
    local day="$1" current="${2:-}" answer
    [[ -t 0 ]] || return 0
    { : </dev/tty; } 2>/dev/null || return 0
    local hint=""
    [[ -n "$current" ]] && hint=" [${current}, Enter keeps]"
    while true; do
        read -r -p "How was your day? 1 (awful) .. 10 (great)${hint}: " answer </dev/tty || return 0
        answer="$(tg_trim "$answer")"
        [[ -z "$answer" ]] && return 0
        if [[ "$answer" =~ ^([1-9]|10)$ ]]; then
            tg_diary_save "$day" "$answer" "" true || return $?
            local label
            tg_diary_mood_label label "$answer"
            printf 'Mood %s/10 (%s) saved for %s.\n' "$answer" "$label" "$day"
            return 0
        fi
        printf 'Please type a number from 1 to 10, or press Enter to skip.\n'
    done
}

tg_diary_cmd() {
    tg_cli_colors
    local sub="${1:-write}"
    [[ $# -gt 0 ]] && shift

    case "$sub" in
        -h|--help|help)
            tg_diary_usage
            ;;
        write|edit|w)
            local day_arg="today" mood=""
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    -m|--mood) mood="${2:-}"; shift 2 || { tg_log_error "--mood needs a number"; return "$TG_EXIT_USAGE"; } ;;
                    -d|--date) day_arg="${2:-}"; shift 2 || { tg_log_error "--date needs a date"; return "$TG_EXIT_USAGE"; } ;;
                    -*) tg_log_error "Unknown option for diary write: $1"; return "$TG_EXIT_USAGE" ;;
                    *) day_arg="$1"; shift ;;
                esac
            done
            local day
            tg_diary_resolve_date day "$day_arg" || return $?
            [[ -n "$mood" ]] && { tg_diary_validate_mood "$mood" || return $?; }
            tg_diary_edit "$day" || return $?
            case "$_TG_DIARY_EDIT_RESULT" in
                saved)     printf 'Saved your diary for %s.\n' "$day" ;;
                unchanged) printf 'No changes to %s.\n' "$day" ;;
                empty)     printf 'The page was empty, so nothing was changed. To delete a day: tg diary delete %s\n' "$day" ;;
            esac
            if [[ -n "$mood" ]]; then
                tg_diary_save "$day" "$mood" "" true || return $?
                printf 'Mood %s/10 saved.\n' "$mood"
            elif [[ "$_TG_DIARY_EDIT_RESULT" == "saved" || -n "$_TG_DIARY_EDIT_MOOD" ]]; then
                _tg_diary_ask_mood "$day" "$_TG_DIARY_EDIT_MOOD"
            fi
            ;;
        add)
            local text="" day_arg="today" mood=""
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    -m|--mood) mood="${2:-}"; shift 2 || { tg_log_error "--mood needs a number"; return "$TG_EXIT_USAGE"; } ;;
                    -d|--date) day_arg="${2:-}"; shift 2 || { tg_log_error "--date needs a date"; return "$TG_EXIT_USAGE"; } ;;
                    -*) tg_log_error "Unknown option for diary add: $1"; return "$TG_EXIT_USAGE" ;;
                    *) text+="${text:+ }$1"; shift ;;
                esac
            done
            if [[ -z "${text//[[:space:]]/}" ]]; then
                tg_log_error 'Nothing to add. Usage: tg diary add "today was a great day" [--mood 8]'
                return "$TG_EXIT_USAGE"
            fi
            local day row old="" _d _m _u
            tg_diary_resolve_date day "$day_arg" || return $?
            [[ -n "$mood" ]] && { tg_diary_validate_mood "$mood" || return $?; }
            row="$(tg_diary_get "$day")" || return $?
            if [[ -n "$row" ]]; then
                IFS=$'\x1f' read -r _d _m old _u <<< "$row"
                old="${old//$TG_DIARY_NL/$'\n'}"
            fi
            local body="$text"
            [[ -n "$old" ]] && body="${old}"$'\n'"${text}"
            tg_diary_save "$day" "$mood" "$body" || return $?
            printf 'Added to your diary for %s.\n' "$day"
            ;;
        mood)
            local mood="" day_arg="today"
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    -d|--date) day_arg="${2:-}"; shift 2 || { tg_log_error "--date needs a date"; return "$TG_EXIT_USAGE"; } ;;
                    -*) tg_log_error "Unknown option for diary mood: $1"; return "$TG_EXIT_USAGE" ;;
                    *) if [[ -z "$mood" ]]; then mood="$1"; else day_arg="$1"; fi; shift ;;
                esac
            done
            if [[ -z "$mood" ]]; then
                tg_log_error "Usage: tg diary mood <1-10> [--date DATE]"
                return "$TG_EXIT_USAGE"
            fi
            tg_diary_validate_mood "$mood" || return $?
            local day label
            tg_diary_resolve_date day "$day_arg" || return $?
            tg_diary_save "$day" "$mood" "" true || return $?
            tg_diary_mood_label label "$mood"
            printf 'Mood for %s: %s/10 (%s).\n' "$day" "$mood" "$label"
            ;;
        show|read|view)
            local day row
            tg_diary_resolve_date day "${1:-today}" || return $?
            row="$(tg_diary_get "$day")" || return $?
            if [[ -z "$row" ]]; then
                printf 'No diary entry for %s yet. Write one with: tg diary write %s\n' "$day" "$day"
                return 0
            fi
            _tg_diary_print_entry "$row"
            ;;
        list|ls)
            local limit=30 month=""
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    -n|--limit) limit="${2:-}"; shift 2 || { tg_log_error "--limit needs a number"; return "$TG_EXIT_USAGE"; } ;;
                    --month) month="${2:-}"; shift 2 || { tg_log_error "--month needs YYYY-MM"; return "$TG_EXIT_USAGE"; } ;;
                    *) tg_log_error "Unknown option for diary list: $1"; return "$TG_EXIT_USAGE" ;;
                esac
            done
            tg_validate_positive_int "$limit" "limit" || return $?
            local rows
            rows="$(tg_diary_rows "$limit" "" "$month")" || return $?
            _tg_diary_print_list "$rows" "No diary entries yet. Start with: tg diary write"
            ;;
        search|find)
            local q="$*"
            if [[ -z "${q//[[:space:]]/}" ]]; then
                tg_log_error "Usage: tg diary search TEXT"
                return "$TG_EXIT_USAGE"
            fi
            local rows
            rows="$(tg_diary_rows 1000 "$q")" || return $?
            _tg_diary_print_list "$rows" "No entries contain '$q'."
            ;;
        stats)
            local days=30
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    --days|-n) days="${2:-}"; shift 2 || { tg_log_error "--days needs a number"; return "$TG_EXIT_USAGE"; } ;;
                    *) tg_log_error "Unknown option for diary stats: $1"; return "$TG_EXIT_USAGE" ;;
                esac
            done
            tg_validate_positive_int "$days" "days" || return $?
            tg_diary_compute_stats "$days" || return $?
            printf '%sDiary - last %d days%s\n' "$C_BOLD" "$days" "$C_RST"
            printf '  Entries      : %d of %d days (%d in total)\n' "$_DS_ENTRIES" "$days" "$_DS_TOTAL"
            if (( _DS_RATED > 0 )); then
                local avg_label
                tg_diary_mood_label avg_label $(( (_DS_AVG10 + 5) / 10 ))
                printf '  Average mood : %d.%d / 10 (%s)\n' $(( _DS_AVG10 / 10 )) $(( _DS_AVG10 % 10 )) "$avg_label"
                printf '  Days         : %s%d great%s, %s%d good%s, %d okay, %s%d bad%s, %s%d awful%s\n' \
                    "$C_GREEN" "$_DS_GREAT" "$C_RST" "$C_GREEN" "$_DS_GOOD" "$C_RST" "$_DS_OKAY" \
                    "$C_YELLOW" "$_DS_BAD" "$C_RST" "$C_RED" "$_DS_AWFUL" "$C_RST"
            else
                printf '  Average mood : no moods yet (tg diary mood N)\n'
            fi
            printf '  Streak       : %d day(s) in a row (best: %d)\n' "$_DS_STREAK" "$_DS_BEST"
            printf '  Last 14 days : %s  (· = no mood)\n' "$_DS_SPARK"
            ;;
        delete|rm)
            local day_arg="" yes="false"
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    -y|--yes) yes="true"; shift ;;
                    -*) tg_log_error "Unknown option for diary delete: $1"; return "$TG_EXIT_USAGE" ;;
                    *) day_arg="$1"; shift ;;
                esac
            done
            if [[ -z "$day_arg" ]]; then
                tg_log_error "Usage: tg diary delete DATE [-y]"
                return "$TG_EXIT_USAGE"
            fi
            local day row
            tg_diary_resolve_date day "$day_arg" || return $?
            row="$(tg_diary_get "$day")" || return $?
            if [[ -z "$row" ]]; then
                printf 'No diary entry for %s.\n' "$day"
                return 0
            fi
            if [[ "$yes" != "true" ]]; then
                if [[ ! -t 0 ]]; then
                    tg_log_error "Refusing to delete without confirmation; pass --yes."
                    return "$TG_EXIT_USAGE"
                fi
                tg_confirm "Delete your diary page for $day? This cannot be undone." || { printf 'Cancelled.\n'; return 0; }
            fi
            tg_diary_remove "$day" || return $?
            printf 'Deleted the diary entry for %s.\n' "$day"
            ;;
        remind|reminder)
            local when="${1:-}"
            if [[ -z "$when" ]]; then
                if [[ -n "${TG_DIARY_REMIND_AT:-}" && "${TG_DIARY_REMIND_AT}" != "off" ]]; then
                    printf 'Diary reminder: every day at %s, if you have not written yet.\n' "$TG_DIARY_REMIND_AT"
                    printf "It is checked by the alerts timer ('tg alerts enable') and while the dashboard is open.\n"
                else
                    printf 'Diary reminder: off. Turn it on with: tg diary remind 22:00\n'
                fi
                return 0
            fi
            if [[ "$when" == "off" || "$when" == "none" ]]; then
                tg_config_set_value TG_DIARY_REMIND_AT "" || return $?
                printf 'Diary reminder turned off.\n'
                return 0
            fi
            [[ "$when" =~ ^[0-9]:[0-5][0-9]$ ]] && when="0${when}"
            if ! tg_diary_valid_time "$when"; then
                tg_log_error "Invalid time '$1': use HH:MM in 24-hour time, e.g. 22:00, or 'off'."
                return "$TG_EXIT_VALIDATION"
            fi
            tg_config_set_value TG_DIARY_REMIND_AT "$when" || return $?
            printf 'Diary reminder set for %s every day (only when today is still empty).\n' "$when"
            printf "Make sure the background check runs: tg alerts enable\n"
            ;;
        export)
            local out=""
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    -o|--output) out="${2:-}"; shift 2 || { tg_log_error "--output needs a file"; return "$TG_EXIT_USAGE"; } ;;
                    *) out="$1"; shift ;;
                esac
            done
            tg_diary_export "$out" || return $?
            printf 'Exported %d entries to %s\n' "$_TG_DIARY_EXPORT_COUNT" "$_TG_DIARY_EXPORT_FILE"
            ;;
        *)
            # "tg diary 2026-12-01" opens that day.
            local day
            if tg_diary_resolve_date day "$sub" 2>/dev/null; then
                tg_diary_cmd write "$day" "$@"
                return $?
            fi
            tg_log_error "Unknown diary subcommand: $sub (see: tg diary --help)"
            return "$TG_EXIT_USAGE"
            ;;
    esac
}

_tg_diary_print_list() {
    local rows="$1" empty_msg="$2" line ds mood body _u first dots wd n=0 col
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        IFS=$'\x1f' read -r ds mood body _u <<< "$line"
        first="${body%%"$TG_DIARY_NL"*}"
        (( ${#first} > 60 )) && first="${first:0:59}…"
        wd="$(date -d "$ds" '+%a' 2>/dev/null)"
        if [[ -n "$mood" ]]; then
            tg_diary_mood_dots dots "$mood"
            col="$C_GREEN"
            (( mood <= 6 )) && col="$C_YELLOW"
            (( mood <= 4 )) && col="$C_RED"
            printf '%s %s  %s%s %2s%s  %s\n' "$ds" "$wd" "$col" "$dots" "$mood" "$C_RST" "$first"
        else
            printf '%s %s  %s%-13s%s  %s\n' "$ds" "$wd" "$C_DIM" "no mood" "$C_RST" "$first"
        fi
        n=$(( n + 1 ))
    done <<< "$rows"
    (( n == 0 )) && printf '%s\n' "$empty_msg"
    return 0
}

# Write every entry, oldest first, to a Markdown file (mode 600).
#   tg_diary_export [file]   default: ~/Documents (or ~) /diary-YYYY-MM-DD.md
tg_diary_export() {
    local out="${1:-}"
    if [[ -z "$out" ]]; then
        local dir="$HOME"
        [[ -d "$HOME/Documents" ]] && dir="$HOME/Documents"
        out="$dir/diary-$(date +%F).md"
    fi
    local rows
    rows="$(tg_diary_rows 100000 "" "" asc)" || return $?
    local line ds mood body _u label n=0 heading
    if ! ( umask 077 && : > "$out" ) 2>/dev/null; then
        tg_log_error "Could not write $out"
        return "$TG_EXIT_ERROR"
    fi
    chmod 600 "$out" 2>/dev/null || true
    {
        printf '# My Diary\n\nExported from Terminal Guardian on %s.\n' "$(date '+%A, %-d %B %Y')"
        while IFS= read -r line; do
            [[ -z "$line" ]] && continue
            IFS=$'\x1f' read -r ds mood body _u <<< "$line"
            heading="$(date -d "$ds" '+%A, %-d %B %Y' 2>/dev/null || printf '%s' "$ds")"
            printf '\n## %s\n\n' "$heading"
            if [[ -n "$mood" ]]; then
                tg_diary_mood_label label "$mood"
                printf '**Mood:** %s/10 (%s)\n\n' "$mood" "$label"
            fi
            [[ -n "$body" ]] && printf '%s\n' "${body//$TG_DIARY_NL/$'\n'}"
            n=$(( n + 1 ))
        done <<< "$rows"
    } > "$out"
    _TG_DIARY_EXPORT_COUNT=$n
    _TG_DIARY_EXPORT_FILE="$out"
}
