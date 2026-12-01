#!/usr/bin/env bash
# Task reminders: create, list, delete, and deliver due reminders as desktop notifications.

if [[ -n "${_TG_PRODUCTIVITY_REMINDERS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_REMINDERS_LOADED=1

tg_reminder_usage() {
    cat <<'EOF'
Usage: tg reminder <subcommand> [options]

Subcommands:
  add --at <when> [--task <id>] [message...]
                Schedule a reminder. <when> accepts 2026-12-01T18:00, "today 17:00",
                "tomorrow 09:00", "+30m", "+2h". Message defaults to the task title.
  list [--all]  Show pending reminders (--all includes delivered ones)
  delete <id>   Delete a reminder
  check         Deliver due reminders now (also run by 'tg alerts check')
EOF
}

tg_reminder_add() {
    local at="" task_id="" message=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help) tg_reminder_usage; return "$TG_EXIT_OK" ;;
            -a|--at)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires a date/time."; return "$TG_EXIT_USAGE"; }
                at="$2"; shift 2 ;;
            -t|--task)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires a task ID."; return "$TG_EXIT_USAGE"; }
                task_id="$2"; shift 2 ;;
            -m|--message)
                [[ $# -ge 2 ]] || { tg_log_error "Option $1 requires text."; return "$TG_EXIT_USAGE"; }
                message="$2"; shift 2 ;;
            -*) tg_log_error "Unknown option for reminder add: $1"; return "$TG_EXIT_USAGE" ;;
            *) message+="${message:+ }$1"; shift ;;
        esac
    done

    if [[ -z "$at" ]]; then
        tg_log_error "Reminder time is required. Usage: tg reminder add --at <when> [--task <id>] [message]"
        return "$TG_EXIT_USAGE"
    fi
    local at_norm
    at_norm="$(tg_normalize_datetime "$at" "reminder time")" || return "$TG_EXIT_VALIDATION"
    [[ -n "$task_id" ]] && { tg_validate_positive_int "$task_id" "task ID" || return $?; }

    tg_db_resolve_backend || return $?

    if [[ -n "$task_id" ]]; then
        local title
        title="$(tg_db_select \
            "SELECT title FROM tasks WHERE id = :'tid'::BIGINT;" \
            "SELECT title FROM tasks WHERE id = ${task_id};" -v tid="$task_id")" || return $?
        if [[ -z "$title" ]]; then
            tg_log_error "Task #$task_id not found."
            return "$TG_EXIT_ERROR"
        fi
        [[ -z "${message//[[:space:]]/}" ]] && message="Task due: $title"
    fi
    tg_validate_non_empty "$message" "reminder message" || return $?

    local new_id
    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
        new_id="$(tg_db_sqlite_query "
            INSERT INTO reminders (task_id, message, remind_at)
            VALUES (${task_id:-NULL}, $(tg_sqlite_quote "$message"), $(tg_sqlite_quote "$at_norm"));
            SELECT last_insert_rowid();
        " -noheader)" || return $?
    else
        new_id="$(tg_db_query "
            INSERT INTO reminders (task_id, message, remind_at)
            VALUES (NULLIF(:'tid', '')::BIGINT, :'msg', :'at'::TIMESTAMPTZ)
            RETURNING id;
        " -t -A -v tid="$task_id" -v msg="$message" -v at="$at_norm")" || return $?
    fi

    printf 'Reminder #%s scheduled for %s: %s\n' "$(tg_trim "$new_id")" \
        "$(date -d "$at_norm" '+%Y-%m-%d %H:%M' 2>/dev/null || printf '%s' "$at_norm")" "$message"
}

tg_reminder_list() {
    local show_all="false"
    case "${1:-}" in
        -a|--all) show_all="true" ;;
        "") ;;
        -h|--help) tg_reminder_usage; return "$TG_EXIT_OK" ;;
        *) tg_log_error "Unknown option for reminder list: $1"; return "$TG_EXIT_USAGE" ;;
    esac

    local sq_filter="r.is_sent = 0"
    [[ "$show_all" == "true" ]] && sq_filter="1=1"

    local rows
    rows="$(tg_db_select "
        SELECT r.id, TO_CHAR(r.remind_at, 'YYYY-MM-DD HH24:MI'),
               CASE WHEN r.is_sent THEN 'sent' WHEN r.remind_at <= NOW() THEN 'due' ELSE 'pending' END,
               COALESCE('#' || r.task_id::TEXT, '-'), r.message
        FROM reminders r
        WHERE (:'show_all' = 'true' OR NOT r.is_sent)
        ORDER BY r.remind_at ASC;
    " "
        SELECT r.id, strftime('%Y-%m-%d %H:%M', r.remind_at, 'localtime'),
               CASE WHEN r.is_sent = 1 THEN 'sent' WHEN datetime(r.remind_at) <= datetime('now') THEN 'due' ELSE 'pending' END,
               COALESCE('#' || r.task_id, '-'), r.message
        FROM reminders r
        WHERE ${sq_filter}
        ORDER BY datetime(r.remind_at) ASC;
    " -v show_all="$show_all")" || return $?

    if [[ -z "$rows" ]]; then
        printf 'No reminders. Add one with: tg reminder add --at "tomorrow 09:00" "Revise OS notes"\n'
        return 0
    fi
    printf '%-5s %-16s %-8s %-6s %s\n' "ID" "WHEN" "STATE" "TASK" "MESSAGE"
    local id when state task msg
    while IFS=$'\x1f' read -r id when state task msg; do
        [[ -z "$id" ]] && continue
        printf '%-5s %-16s %-8s %-6s %s\n' "$id" "$when" "$state" "$task" "$msg"
    done <<< "$rows"
}

tg_reminder_delete() {
    local rid="${1:-}"
    [[ -n "$rid" ]] || { tg_log_error "Reminder ID is required. Usage: tg reminder delete <id>"; return "$TG_EXIT_USAGE"; }
    tg_validate_positive_int "$rid" "reminder ID" || return $?
    tg_db_resolve_backend || return $?

    local deleted
    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
        deleted="$(tg_db_sqlite_query "DELETE FROM reminders WHERE id = ${rid}; SELECT changes();" -noheader)" || return $?
    else
        deleted="$(tg_db_query "DELETE FROM reminders WHERE id = :'rid'::BIGINT RETURNING id;" -t -A -v rid="$rid")" || return $?
        [[ -n "$deleted" ]] && deleted=1 || deleted=0
    fi
    if [[ "$(tg_trim "$deleted")" == "0" ]]; then
        tg_log_error "Reminder #$rid not found."
        return "$TG_EXIT_ERROR"
    fi
    printf 'Deleted reminder #%s.\n' "$rid"
}

# Deliver due reminders. Prints one line per delivered reminder; sets
# TG_REMINDERS_SENT to the number delivered.
tg_reminders_check_due() {
    TG_REMINDERS_SENT=0
    tg_db_resolve_backend || return $?

    local rows
    rows="$(tg_db_select "
        SELECT r.id, r.message FROM reminders r
        WHERE NOT r.is_sent AND r.remind_at <= NOW()
        ORDER BY r.remind_at ASC LIMIT 20;
    " "
        SELECT r.id, r.message FROM reminders r
        WHERE r.is_sent = 0 AND datetime(r.remind_at) <= datetime('now')
        ORDER BY datetime(r.remind_at) ASC LIMIT 20;
    ")" || return $?

    local id msg
    while IFS=$'\x1f' read -r id msg; do
        [[ -z "$id" ]] && continue
        if declare -F tg_notify_send >/dev/null 2>&1; then
            tg_notify_send "Reminder" "$msg" normal || true
        fi
        if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
            tg_db_sqlite_query "UPDATE reminders SET is_sent = 1 WHERE id = ${id};" >/dev/null || return $?
        else
            tg_db_query "UPDATE reminders SET is_sent = TRUE WHERE id = :'rid'::BIGINT;" -v rid="$id" >/dev/null || return $?
        fi
        printf 'Reminder #%s delivered: %s\n' "$id" "$msg"
        TG_REMINDERS_SENT=$(( TG_REMINDERS_SENT + 1 ))
    done <<< "$rows"
}

tg_reminder_cmd() {
    local subcmd="${1:-list}"
    shift || true
    case "$subcmd" in
        -h|--help|help) tg_reminder_usage ;;
        add)            tg_reminder_add "$@" ;;
        list|ls)        tg_reminder_list "$@" ;;
        delete|rm)      tg_reminder_delete "$@" ;;
        check)
            tg_reminders_check_due || return $?
            (( TG_REMINDERS_SENT == 0 )) && printf 'No reminders due.\n'
            return 0
            ;;
        *)
            tg_log_error "Unknown reminder subcommand: $subcmd"
            tg_reminder_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
