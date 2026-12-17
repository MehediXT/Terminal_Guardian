#!/usr/bin/env bash
# Task CRUD and query module for Terminal Guardian.

if [[ -n "${_TG_PRODUCTIVITY_TASKS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_TASKS_LOADED=1

_tg_tasks_ensure_categories_loaded() {
    if declare -F tg_category_get_or_create_id >/dev/null 2>&1; then
        return 0
    fi
    if declare -F tg_load_module >/dev/null 2>&1; then
        tg_load_module "productivity/categories.sh"
        return $?
    fi
    local mod_dir
    mod_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    # shellcheck source=categories.sh
    source "$mod_dir/categories.sh"
}

tg_task_usage() {
    cat <<'EOF'
Usage: tg task <subcommand> [options]

Subcommands:
  add        Create a new task
  list       List active tasks (use --all for completed/cancelled)
  today      Show active tasks due today
  show       Show details for a task ID
  update     Update an existing task
  start      Mark a task as in progress
  complete   Mark a task as completed
  reopen     Reopen a completed or cancelled task
  delete     Delete a task
  overdue    List active overdue tasks
  search     Find tasks by words in the title or description

Run "tg task <subcommand> --help" for subcommand options.
EOF
}

_tg_task_validate_title() {
    local title="$1"
    local trimmed

    tg_validate_non_empty "$title" "task title" || return $?
    trimmed="$(tg_trim "$title")"
    if (( ${#trimmed} > 200 )); then
        tg_log_error "Invalid task title: must be 200 characters or fewer."
        return "$TG_EXIT_VALIDATION"
    fi
}

_tg_task_require_opt_arg() {
    local opt="$1"
    local count="$2"
    if (( count < 2 )); then
        tg_log_error "Option $opt requires a value."
        return "$TG_EXIT_USAGE"
    fi
}

# Make % and _ in user text match themselves in LIKE/ILIKE (escape char: \).
_tg_task_like_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//%/\\%}"
    s="${s//_/\\_}"
    printf '%s' "$s"
}

# search_query holds one or more terms separated by \x1f; a task matches
# when every term appears in its title or description.
_tg_task_query_table() {
    local status_filter="$1"
    local priority_filter="$2"
    local category_filter="$3"
    local include_all="$4"
    local search_query="$5"
    local limit_val="$6"
    local date_mode="$7"
    local order_clause="$8"

    local backend output
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        local -a where_parts=()
        if [[ -n "$status_filter" ]]; then
            where_parts+=("t.status = $(tg_sqlite_quote "$status_filter")")
        elif [[ "$include_all" != "true" ]]; then
            where_parts+=("t.status IN ('pending', 'in_progress')")
        fi
        if [[ -n "$priority_filter" ]]; then
            where_parts+=("t.priority = $(tg_sqlite_quote "$priority_filter")")
        fi
        if [[ -n "$category_filter" ]]; then
            where_parts+=("LOWER(COALESCE(c.name, '')) = LOWER($(tg_sqlite_quote "$category_filter"))")
        fi
        if [[ -n "$search_query" ]]; then
            local -a terms=()
            local term q_sq
            IFS=$'\x1f' read -r -a terms <<< "$search_query"
            for term in "${terms[@]}"; do
                [[ -n "$term" ]] || continue
                q_sq="$(tg_sqlite_quote "$(_tg_task_like_escape "$term")")"
                where_parts+=("(LOWER(t.title) LIKE '%' || LOWER(${q_sq}) || '%' ESCAPE '\\' OR LOWER(COALESCE(t.description, '')) LIKE '%' || LOWER(${q_sq}) || '%' ESCAPE '\\')")
            done
        fi
        case "$date_mode" in
            today)
                where_parts+=("t.deadline IS NOT NULL AND date(t.deadline, 'localtime') = date('now', 'localtime')")
                ;;
            today_or_overdue)
                where_parts+=("t.deadline IS NOT NULL AND date(t.deadline, 'localtime') <= date('now', 'localtime')")
                ;;
            overdue)
                where_parts+=("t.deadline IS NOT NULL AND datetime(t.deadline) < datetime('now')")
                ;;
            *) ;;
        esac

        local where_sql="1=1"
        local part
        for part in "${where_parts[@]}"; do
            where_sql+=" AND $part"
        done

        local sq_order="${order_clause//NULLS LAST/}"
        output="$(
            tg_db_sqlite_query "
                SELECT
                    t.id,
                    t.title,
                    COALESCE(c.name, '-') AS category,
                    t.priority,
                    t.status,
                    COALESCE(strftime('%Y-%m-%d %H:%M', t.deadline, 'localtime'), SUBSTR(REPLACE(t.deadline, 'T', ' '), 1, 16), '-') AS deadline,
                    COALESCE(CAST(t.estimated_minutes AS TEXT) || 'm', '-') AS est
                FROM tasks t
                LEFT JOIN categories c ON c.id = t.category_id
                WHERE $where_sql
                ORDER BY $sq_order
                LIMIT ${limit_val:-100};
            " -header -column
        )" || return $?

        local line_count=0 _l
        if [[ -n "$output" ]]; then
            while IFS= read -r _l; do
                line_count=$(( line_count + 1 ))
                (( line_count >= 3 )) && break
            done <<< "$output"
        fi
        if (( line_count < 3 )); then
            printf 'No matching tasks.\n'
        else
            printf '%s\n' "$output"
        fi
        return 0
    fi

    local pg_search="" term
    if [[ -n "$search_query" ]]; then
        local -a pg_terms=()
        IFS=$'\x1f' read -r -a pg_terms <<< "$search_query"
        for term in "${pg_terms[@]}"; do
            pg_search+="$(_tg_task_like_escape "$term")"$'\x1f'
        done
        pg_search="${pg_search%$'\x1f'}"
    fi

    local extra_where=""
    case "$date_mode" in
        today)
            extra_where="AND t.deadline IS NOT NULL AND t.deadline::date = CURRENT_DATE"
            ;;
        today_or_overdue)
            extra_where="AND t.deadline IS NOT NULL AND t.deadline::date <= CURRENT_DATE"
            ;;
        overdue)
            extra_where="AND t.deadline IS NOT NULL AND t.deadline < NOW()"
            ;;
        *) ;;
    esac

    output="$(
        tg_db_query "
            SELECT
                t.id,
                t.title,
                COALESCE(c.name, '-') AS category,
                t.priority,
                t.status,
                COALESCE(TO_CHAR(t.deadline, 'YYYY-MM-DD HH24:MI'), '-') AS deadline,
                COALESCE(t.estimated_minutes::TEXT || 'm', '-') AS est
            FROM tasks t
            LEFT JOIN categories c ON c.id = t.category_id
            WHERE
                (
                    (:'status_filter' <> '' AND t.status = :'status_filter')
                    OR (:'status_filter' = '' AND :'include_all' = 'true')
                    OR (:'status_filter' = '' AND :'include_all' <> 'true' AND t.status IN ('pending', 'in_progress'))
                )
                AND (:'priority_filter' = '' OR t.priority = :'priority_filter')
                AND (:'category_filter' = '' OR LOWER(c.name) = LOWER(:'category_filter'))
                AND (
                    :'search_query' = ''
                    OR NOT EXISTS (
                        SELECT 1
                        FROM unnest(string_to_array(:'search_query', chr(31))) AS w(term)
                        WHERE w.term <> ''
                          AND NOT (
                              t.title ILIKE '%' || w.term || '%'
                              OR COALESCE(t.description, '') ILIKE '%' || w.term || '%'
                          )
                    )
                )
                $extra_where
            ORDER BY $order_clause
            LIMIT COALESCE(NULLIF(:'limit_val', '')::INTEGER, 100);
        " \
            -P "null=-" \
            -v status_filter="$status_filter" \
            -v priority_filter="$priority_filter" \
            -v category_filter="$category_filter" \
            -v include_all="$include_all" \
            -v search_query="$pg_search" \
            -v limit_val="$limit_val"
    )" || return $?

    printf '%s\n' "$output"
}

tg_task_add() {
    local title=""
    local description=""
    local priority="medium"
    local status="pending"
    local category=""
    local deadline=""
    local estimate=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: tg task add [<title>] [options]

Options:
  -t, --title <text>        Task title (required; max 200 chars)
  -d, --description <text>  Task description
  -p, --priority <level>    low | medium | high | critical (default: medium)
  -s, --status <status>     pending | in_progress | completed | cancelled (default: pending)
  -c, --category <name>     Category name (created automatically if new)
      --deadline <when>     Deadline: 2026-12-01 (end of day), 2026-12-01T18:00,
                            "today 17:00", "tomorrow", "+2h", "+3d"
  -e, --estimate <minutes>  Estimated duration in minutes
EOF
                return "$TG_EXIT_OK"
                ;;
            -t|--title)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                title="$2"
                shift 2
                ;;
            -d|--description)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                description="$2"
                shift 2
                ;;
            -p|--priority)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                priority="$2"
                shift 2
                ;;
            -s|--status)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                status="$2"
                shift 2
                ;;
            -c|--category)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                category="$2"
                shift 2
                ;;
            --deadline)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                deadline="$2"
                shift 2
                ;;
            -e|--estimate)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                estimate="$2"
                shift 2
                ;;
            -*)
                tg_log_error "Unknown option for task add: $1"
                return "$TG_EXIT_USAGE"
                ;;
            *)
                if [[ -n "$title" ]]; then
                    tg_log_error "Unexpected argument: $1"
                    return "$TG_EXIT_USAGE"
                fi
                title="$1"
                shift
                ;;
        esac
    done

    if [[ -z "$title" && -t 0 ]]; then
        read -r -p "Task title: " title
        if [[ -z "$description" ]]; then
            read -r -p "Description (optional): " description
        fi
        if [[ "$priority" == "medium" ]]; then
            local input_priority
            read -r -p "Priority [low|medium|high|critical] (medium): " input_priority
            [[ -n "$input_priority" ]] && priority="$input_priority"
        fi
        if [[ -z "$category" ]]; then
            read -r -p "Category (optional): " category
        fi
        if [[ -z "$deadline" ]]; then
            read -r -p "Deadline (YYYY-MM-DD, 'tomorrow', '+2d'; optional): " deadline
        fi
        if [[ -z "$estimate" ]]; then
            read -r -p "Estimated minutes (optional): " estimate
        fi
    fi

    _tg_task_validate_title "$title" || return $?
    title="$(tg_trim "$title")"
    tg_validate_priority "$priority" || return $?
    tg_validate_task_status "$status" || return $?
    if [[ -n "$deadline" ]]; then
        deadline="$(tg_normalize_datetime "$deadline" "deadline")" || return "$TG_EXIT_VALIDATION"
    fi
    if [[ -n "$estimate" ]]; then
        tg_validate_positive_int "$estimate" "estimated minutes" || return $?
    fi

    tg_db_resolve_backend || return $?
    local category_id=""
    if [[ -n "${category//[[:space:]]/}" ]]; then
        _tg_tasks_ensure_categories_loaded || return $?
        category_id="$(tg_category_get_or_create_id "$category")" || return $?
    fi

    local backend created_id
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        local sq_cat="${category_id:-NULL}"
        local sq_est="${estimate:-NULL}"
        local sq_cmp="NULL"
        [[ "$status" == "completed" ]] && sq_cmp="strftime('%Y-%m-%dT%H:%M:%SZ', 'now')"

        created_id="$(
            tg_db_sqlite_query "
                INSERT INTO tasks (
                    category_id, title, description, priority, status,
                    deadline, estimated_minutes, completed_at
                )
                VALUES (
                    ${sq_cat},
                    $(tg_sqlite_quote "$title"),
                    $(tg_sqlite_nullable "$description"),
                    $(tg_sqlite_quote "$priority"),
                    $(tg_sqlite_quote "$status"),
                    $(tg_sqlite_nullable "$deadline"),
                    ${sq_est},
                    ${sq_cmp}
                );
                SELECT last_insert_rowid();
            " -noheader
        )" || return $?
    else
        created_id="$(
            tg_db_query "
                INSERT INTO tasks (
                    category_id,
                    title,
                    description,
                    priority,
                    status,
                    deadline,
                    estimated_minutes,
                    completed_at
                )
                VALUES (
                    NULLIF(:'category_id', '')::BIGINT,
                    :'title',
                    NULLIF(:'description', ''),
                    :'priority',
                    :'status',
                    NULLIF(:'deadline', '')::TIMESTAMPTZ,
                    NULLIF(:'estimate', '')::INTEGER,
                    CASE WHEN :'status' = 'completed' THEN NOW() ELSE NULL END
                )
                RETURNING id;
            " \
                -t -A \
                -v category_id="$category_id" \
                -v title="$title" \
                -v description="$description" \
                -v priority="$priority" \
                -v status="$status" \
                -v deadline="$deadline" \
                -v estimate="$estimate"
        )" || return $?
    fi

    created_id="$(tg_trim "$created_id")"
    printf 'Created task #%s: %s (priority: %s, status: %s)\n' \
        "$created_id" "$title" "$priority" "$status"
}

tg_task_list() {
    local status_filter=""
    local priority_filter=""
    local category_filter=""
    local include_all="false"
    local search_query=""
    local limit_val="100"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: tg task list [options]

Options:
  -s, --status <status>     Filter by status (pending|in_progress|completed|cancelled)
  -p, --priority <level>    Filter by priority (low|medium|high|critical)
  -c, --category <name>     Filter by category name
  -a, --all                 Include completed and cancelled tasks
      --search <text>       Filter by substring in title or description
      --limit <n>           Maximum rows to show (default: 100)
EOF
                return "$TG_EXIT_OK"
                ;;
            -s|--status)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                status_filter="$2"
                shift 2
                ;;
            -p|--priority)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                priority_filter="$2"
                shift 2
                ;;
            -c|--category)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                category_filter="$2"
                shift 2
                ;;
            -a|--all)
                include_all="true"
                shift
                ;;
            --search)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                search_query="$2"
                shift 2
                ;;
            --limit)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                limit_val="$2"
                shift 2
                ;;
            *)
                tg_log_error "Unknown option for task list: $1"
                return "$TG_EXIT_USAGE"
                ;;
        esac
    done

    if [[ -n "$status_filter" ]]; then
        tg_validate_task_status "$status_filter" || return $?
    fi
    if [[ -n "$priority_filter" ]]; then
        tg_validate_priority "$priority_filter" || return $?
    fi
    if [[ -n "$category_filter" ]]; then
        tg_validate_non_empty "$category_filter" "category" || return $?
        category_filter="$(tg_trim "$category_filter")"
    fi
    tg_validate_positive_int "$limit_val" "limit" || return $?

    local order_clause
    order_clause="
        CASE t.priority
            WHEN 'critical' THEN 1
            WHEN 'high' THEN 2
            WHEN 'medium' THEN 3
            ELSE 4
        END ASC,
        t.deadline ASC NULLS LAST,
        t.id ASC
    "

    _tg_task_query_table \
        "$status_filter" \
        "$priority_filter" \
        "$category_filter" \
        "$include_all" \
        "$search_query" \
        "$limit_val" \
        "" \
        "$order_clause"
}

tg_task_today() {
    local include_overdue="false"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: tg task today [--include-overdue]

List active (pending or in_progress) tasks whose deadline falls today.
EOF
                return "$TG_EXIT_OK"
                ;;
            --include-overdue)
                include_overdue="true"
                shift
                ;;
            *)
                tg_log_error "Unknown option for task today: $1"
                return "$TG_EXIT_USAGE"
                ;;
        esac
    done

    local date_mode="today"
    if [[ "$include_overdue" == "true" ]]; then
        date_mode="today_or_overdue"
    fi

    _tg_task_query_table \
        "" "" "" "false" "" "100" \
        "$date_mode" \
        "t.deadline ASC, t.id ASC"
}

tg_task_overdue() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        cat <<'EOF'
Usage: tg task overdue

List active (pending or in_progress) tasks with a deadline in the past.
EOF
        return "$TG_EXIT_OK"
    fi

    if [[ $# -gt 0 ]]; then
        tg_log_error "Unexpected argument for task overdue: $1"
        return "$TG_EXIT_USAGE"
    fi

    _tg_task_query_table \
        "" "" "" "false" "" "100" \
        "overdue" \
        "t.deadline ASC, t.id ASC"
}

tg_task_show() {
    local task_id="${1:-}"

    if [[ "$task_id" == "-h" || "$task_id" == "--help" ]]; then
        cat <<'EOF'
Usage: tg task show <id>
EOF
        return "$TG_EXIT_OK"
    fi

    if [[ -z "$task_id" ]]; then
        tg_log_error "Task ID is required. Usage: tg task show <id>"
        return "$TG_EXIT_USAGE"
    fi
    tg_validate_positive_int "$task_id" "task ID" || return $?

    local backend row
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        row="$(
            tg_db_sqlite_query "
                SELECT
                    t.id,
                    t.title,
                    REPLACE(REPLACE(COALESCE(NULLIF(t.description, ''), '-'), char(10), ' '), char(13), ''),
                    COALESCE(c.name, '-'),
                    t.priority,
                    t.status,
                    COALESCE(strftime('%Y-%m-%d %H:%M', t.deadline, 'localtime'), t.deadline, '-'),
                    COALESCE(CAST(t.estimated_minutes AS TEXT) || ' min', '-'),
                    strftime('%Y-%m-%d %H:%M', t.created_at, 'localtime'),
                    strftime('%Y-%m-%d %H:%M', t.updated_at, 'localtime'),
                    COALESCE(strftime('%Y-%m-%d %H:%M', t.completed_at, 'localtime'), '-'),
                    COALESCE((SELECT SUM(COALESCE(f.actual_seconds, 0)) FROM focus_sessions f WHERE f.task_id = t.id), 0),
                    (SELECT COUNT(*) FROM focus_sessions f WHERE f.task_id = t.id)
                FROM tasks t
                LEFT JOIN categories c ON c.id = t.category_id
                WHERE t.id = ${task_id}
                LIMIT 1;
            " -noheader -separator $'\x1f'
        )" || return $?
    else
        row="$(
            tg_db_query "
                SELECT
                    t.id,
                    t.title,
                    COALESCE(NULLIF(t.description, ''), '-'),
                    COALESCE(c.name, '-'),
                    t.priority,
                    t.status,
                    COALESCE(TO_CHAR(t.deadline, 'YYYY-MM-DD HH24:MI'), '-'),
                    COALESCE(t.estimated_minutes::TEXT || ' min', '-'),
                    TO_CHAR(t.created_at, 'YYYY-MM-DD HH24:MI'),
                    TO_CHAR(t.updated_at, 'YYYY-MM-DD HH24:MI'),
                    COALESCE(TO_CHAR(t.completed_at, 'YYYY-MM-DD HH24:MI'), '-'),
                    COALESCE((SELECT SUM(COALESCE(f.actual_seconds, 0)) FROM focus_sessions f WHERE f.task_id = t.id), 0),
                    (SELECT COUNT(*) FROM focus_sessions f WHERE f.task_id = t.id)
                FROM tasks t
                LEFT JOIN categories c ON c.id = t.category_id
                WHERE t.id = :'task_id'::BIGINT
                LIMIT 1;
            " -t -A -F $'\x1f' -v task_id="$task_id"
        )" || return $?
    fi

    if [[ -z "$row" ]]; then
        tg_log_error "Task #$task_id not found."
        return "$TG_EXIT_ERROR"
    fi

    local id title desc cat priority status deadline est created updated completed focus_secs focus_count
    IFS=$'\x1f' read -r id title desc cat priority status deadline est created updated completed focus_secs focus_count <<< "$row"

    printf 'Task #%s\n' "$id"
    tg_print_hr
    printf 'Title:       %s\n' "$title"
    printf 'Category:    %s\n' "$cat"
    printf 'Priority:    %s\n' "$priority"
    printf 'Status:      %s\n' "$status"
    printf 'Deadline:    %s\n' "$deadline"
    printf 'Estimate:    %s\n' "$est"
    printf 'Created:     %s\n' "$created"
    printf 'Updated:     %s\n' "$updated"
    printf 'Completed:   %s\n' "$completed"
    printf 'Focused:     %s (%s session(s))\n' "$(tg_format_duration "${focus_secs:-0}")" "${focus_count:-0}"
    printf 'Description: %s\n' "${desc:--}"
}

tg_task_update() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        cat <<'EOF'
Usage: tg task update <id> [options]

Options:
  -t, --title <text>        New title
  -d, --description <text>  New description (use "none" or "" to clear)
  -p, --priority <level>    low | medium | high | critical
  -s, --status <status>     pending | in_progress | completed | cancelled
  -c, --category <name>     Category name (use "none" or "" to clear)
      --deadline <when>     Deadline (ISO-8601, "tomorrow", "+2d"; "none" or "" clears)
  -e, --estimate <minutes>  Estimated minutes (use "none" or "" to clear)
EOF
        return "$TG_EXIT_OK"
    fi

    local task_id="${1:-}"
    if [[ -z "$task_id" ]]; then
        tg_log_error "Task ID is required. Usage: tg task update <id> [options]"
        return "$TG_EXIT_USAGE"
    fi
    tg_validate_positive_int "$task_id" "task ID" || return $?
    shift

    local set_title="0" title=""
    local set_desc="0" description=""
    local set_priority="0" priority=""
    local set_status="0" status=""
    local set_category="0" category_id=""
    local set_deadline="0" deadline=""
    local set_estimate="0" estimate=""
    local category_name=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                tg_task_update --help
                return "$TG_EXIT_OK"
                ;;
            -t|--title)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                set_title="1"
                title="$2"
                shift 2
                ;;
            -d|--description)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                set_desc="1"
                description="$2"
                shift 2
                ;;
            -p|--priority)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                set_priority="1"
                priority="$2"
                shift 2
                ;;
            -s|--status)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                set_status="1"
                status="$2"
                shift 2
                ;;
            -c|--category)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                set_category="1"
                category_name="$2"
                shift 2
                ;;
            --deadline)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                set_deadline="1"
                deadline="$2"
                shift 2
                ;;
            -e|--estimate)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                set_estimate="1"
                estimate="$2"
                shift 2
                ;;
            *)
                tg_log_error "Unknown option for task update: $1"
                return "$TG_EXIT_USAGE"
                ;;
        esac
    done

    if [[ "$set_title$set_desc$set_priority$set_status$set_category$set_deadline$set_estimate" == "0000000" ]]; then
        tg_log_error "No fields provided to update. Run 'tg task update --help' for options."
        return "$TG_EXIT_USAGE"
    fi

    if [[ "$set_title" == "1" ]]; then
        _tg_task_validate_title "$title" || return $?
        title="$(tg_trim "$title")"
    fi
    if [[ "$set_desc" == "1" && "$description" == "none" ]]; then
        description=""
    fi
    if [[ "$set_priority" == "1" ]]; then
        tg_validate_priority "$priority" || return $?
    fi
    if [[ "$set_status" == "1" ]]; then
        tg_validate_task_status "$status" || return $?
    fi
    if [[ "$set_category" == "1" ]]; then
        if [[ -n "$category_name" && "$category_name" != "none" ]]; then
            _tg_tasks_ensure_categories_loaded || return $?
            category_id="$(tg_category_get_or_create_id "$category_name")" || return $?
        else
            category_id=""
        fi
    fi
    if [[ "$set_deadline" == "1" ]]; then
        if [[ "$deadline" == "none" ]]; then
            deadline=""
        elif [[ -n "$deadline" ]]; then
            deadline="$(tg_normalize_datetime "$deadline" "deadline")" || return "$TG_EXIT_VALIDATION"
        fi
    fi
    if [[ "$set_estimate" == "1" ]]; then
        if [[ "$estimate" == "none" ]]; then
            estimate=""
        elif [[ -n "$estimate" ]]; then
            tg_validate_positive_int "$estimate" "estimated minutes" || return $?
        fi
    fi

    local backend updated_title
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        local -a set_parts=()
        [[ "$set_title" == "1" ]]    && set_parts+=("title = $(tg_sqlite_quote "$title")")
        [[ "$set_desc" == "1" ]]     && set_parts+=("description = $(tg_sqlite_nullable "$description")")
        [[ "$set_priority" == "1" ]] && set_parts+=("priority = $(tg_sqlite_quote "$priority")")
        if [[ "$set_status" == "1" ]]; then
            set_parts+=("status = $(tg_sqlite_quote "$status")")
            if [[ "$status" == "completed" ]]; then
                set_parts+=("completed_at = COALESCE(completed_at, strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))")
            else
                set_parts+=("completed_at = NULL")
            fi
        fi
        [[ "$set_category" == "1" ]] && set_parts+=("category_id = ${category_id:-NULL}")
        [[ "$set_deadline" == "1" ]] && set_parts+=("deadline = $(tg_sqlite_nullable "$deadline")")
        [[ "$set_estimate" == "1" ]] && set_parts+=("estimated_minutes = ${estimate:-NULL}")
        set_parts+=("updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')")

        local set_sql part
        set_sql=""
        for part in "${set_parts[@]}"; do
            set_sql+="${set_sql:+, }${part}"
        done

        updated_title="$(
            tg_db_sqlite_query "
                UPDATE tasks SET ${set_sql} WHERE id = ${task_id};
                SELECT title FROM tasks WHERE id = ${task_id} LIMIT 1;
            " -noheader
        )" || return $?
    else
        updated_title="$(
            tg_db_query "
                UPDATE tasks
                SET
                    title = CASE WHEN :'set_title' = '1' THEN :'title' ELSE title END,
                    description = CASE WHEN :'set_desc' = '1' THEN NULLIF(:'description', '') ELSE description END,
                    priority = CASE WHEN :'set_priority' = '1' THEN :'priority' ELSE priority END,
                    status = CASE WHEN :'set_status' = '1' THEN :'status' ELSE status END,
                    category_id = CASE WHEN :'set_category' = '1' THEN NULLIF(:'category_id', '')::BIGINT ELSE category_id END,
                    deadline = CASE WHEN :'set_deadline' = '1' THEN NULLIF(:'deadline', '')::TIMESTAMPTZ ELSE deadline END,
                    estimated_minutes = CASE WHEN :'set_estimate' = '1' THEN NULLIF(:'estimate', '')::INTEGER ELSE estimated_minutes END,
                    completed_at = CASE
                        WHEN :'set_status' <> '1' THEN completed_at
                        WHEN :'status' = 'completed' THEN COALESCE(completed_at, NOW())
                        ELSE NULL
                    END,
                    updated_at = NOW()
                WHERE id = :'task_id'::BIGINT
                RETURNING title;
            " \
                -t -A \
                -v task_id="$task_id" \
                -v set_title="$set_title" -v title="$title" \
                -v set_desc="$set_desc" -v description="$description" \
                -v set_priority="$set_priority" -v priority="$priority" \
                -v set_status="$set_status" -v status="$status" \
                -v set_category="$set_category" -v category_id="$category_id" \
                -v set_deadline="$set_deadline" -v deadline="$deadline" \
                -v set_estimate="$set_estimate" -v estimate="$estimate"
        )" || return $?
    fi

    if [[ -z "$updated_title" ]]; then
        tg_log_error "Task #$task_id not found."
        return "$TG_EXIT_ERROR"
    fi

    printf 'Updated task #%s: %s\n' "$task_id" "$updated_title"
}

_tg_task_set_status() {
    local task_id="$1"
    local target_status="$2"
    local action_label="$3"

    local backend updated_title
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        local cmp_expr="NULL"
        [[ "$target_status" == "completed" ]] && cmp_expr="COALESCE(completed_at, strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))"
        updated_title="$(
            tg_db_sqlite_query "
                UPDATE tasks
                SET status = $(tg_sqlite_quote "$target_status"),
                    completed_at = ${cmp_expr},
                    updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
                WHERE id = ${task_id};
                SELECT title FROM tasks WHERE id = ${task_id} LIMIT 1;
            " -noheader
        )" || return $?
    else
        updated_title="$(
            tg_db_query "
                UPDATE tasks
                SET
                    status = :'target_status',
                    completed_at = CASE
                        WHEN :'target_status' = 'completed' THEN COALESCE(completed_at, NOW())
                        ELSE NULL
                    END,
                    updated_at = NOW()
                WHERE id = :'task_id'::BIGINT
                RETURNING title;
            " -t -A -v task_id="$task_id" -v target_status="$target_status"
        )" || return $?
    fi

    if [[ -z "$updated_title" ]]; then
        tg_log_error "Task #$task_id not found."
        return "$TG_EXIT_ERROR"
    fi

    printf '%s task #%s: %s\n' "$action_label" "$task_id" "$updated_title"
}

tg_task_complete() {
    local task_id="${1:-}"
    if [[ "$task_id" == "-h" || "$task_id" == "--help" ]]; then
        cat <<'EOF'
Usage: tg task complete <id>
EOF
        return "$TG_EXIT_OK"
    fi
    if [[ -z "$task_id" ]]; then
        tg_log_error "Task ID is required. Usage: tg task complete <id>"
        return "$TG_EXIT_USAGE"
    fi
    tg_validate_positive_int "$task_id" "task ID" || return $?
    _tg_task_set_status "$task_id" "completed" "Completed"
}

tg_task_start() {
    local task_id="${1:-}"
    if [[ "$task_id" == "-h" || "$task_id" == "--help" ]]; then
        printf 'Usage: tg task start <id>\n'
        return "$TG_EXIT_OK"
    fi
    if [[ -z "$task_id" ]]; then
        tg_log_error "Task ID is required. Usage: tg task start <id>"
        return "$TG_EXIT_USAGE"
    fi
    tg_validate_positive_int "$task_id" "task ID" || return $?
    _tg_task_set_status "$task_id" "in_progress" "Started"
}

tg_task_reopen() {
    local task_id="${1:-}"
    if [[ "$task_id" == "-h" || "$task_id" == "--help" ]]; then
        cat <<'EOF'
Usage: tg task reopen <id>
EOF
        return "$TG_EXIT_OK"
    fi
    if [[ -z "$task_id" ]]; then
        tg_log_error "Task ID is required. Usage: tg task reopen <id>"
        return "$TG_EXIT_USAGE"
    fi
    tg_validate_positive_int "$task_id" "task ID" || return $?
    _tg_task_set_status "$task_id" "pending" "Reopened"
}

tg_task_delete() {
    local task_id=""
    local auto_yes="false"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: tg task delete <id> [-y|--yes]
EOF
                return "$TG_EXIT_OK"
                ;;
            -y|--yes)
                auto_yes="true"
                shift
                ;;
            -*)
                tg_log_error "Unknown option for task delete: $1"
                return "$TG_EXIT_USAGE"
                ;;
            *)
                if [[ -n "$task_id" ]]; then
                    tg_log_error "Unexpected argument: $1"
                    return "$TG_EXIT_USAGE"
                fi
                task_id="$1"
                shift
                ;;
        esac
    done

    if [[ -z "$task_id" ]]; then
        tg_log_error "Task ID is required. Usage: tg task delete <id> [-y|--yes]"
        return "$TG_EXIT_USAGE"
    fi
    tg_validate_positive_int "$task_id" "task ID" || return $?

    local backend existing_title
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        existing_title="$(
            tg_db_sqlite_query \
                "SELECT title FROM tasks WHERE id = ${task_id} LIMIT 1;" \
                -noheader
        )" || return $?
    else
        existing_title="$(
            tg_db_query \
                "SELECT title FROM tasks WHERE id = :'task_id'::BIGINT LIMIT 1;" \
                -t -A -v task_id="$task_id"
        )" || return $?
    fi

    if [[ -z "$existing_title" ]]; then
        tg_log_error "Task #$task_id not found."
        return "$TG_EXIT_ERROR"
    fi

    if [[ "$auto_yes" != "true" ]]; then
        if ! tg_confirm "Delete task #$task_id '$existing_title'?"; then
            printf 'Cancelled.\n'
            return "$TG_EXIT_OK"
        fi
    fi

    if [[ "$backend" == "sqlite" ]]; then
        tg_db_sqlite_query "DELETE FROM tasks WHERE id = ${task_id};" >/dev/null || return $?
    else
        tg_db_query \
            "DELETE FROM tasks WHERE id = :'task_id'::BIGINT;" \
            -v task_id="$task_id" >/dev/null || return $?
    fi

    printf 'Deleted task #%s: %s\n' "$task_id" "$existing_title"
}

tg_task_search() {
    local -a terms=()
    local include_all="true"
    local limit_val="100"
    local word

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                cat <<'EOF'
Usage: tg task search <words...> [options]

Find tasks whose title or description contains every word, in any order,
ignoring case. Completed and cancelled tasks are included. Quote words to
match them as one phrase, e.g. tg task search "lab report".

Options:
      --active              Only pending and in-progress tasks
      --limit <n>           Maximum rows to show (default: 100)
EOF
                return "$TG_EXIT_OK"
                ;;
            --active)
                include_all="false"
                shift
                ;;
            --limit)
                _tg_task_require_opt_arg "$1" "$#" || return $?
                limit_val="$2"
                shift 2
                ;;
            --)
                shift
                break
                ;;
            -*)
                tg_log_error "Unknown option for task search: $1"
                return "$TG_EXIT_USAGE"
                ;;
            *)
                word="$(tg_trim "$1")"
                [[ -n "$word" ]] && terms+=("$word")
                shift
                ;;
        esac
    done
    for word in "$@"; do
        word="$(tg_trim "$word")"
        [[ -n "$word" ]] && terms+=("$word")
    done

    if (( ${#terms[@]} == 0 )); then
        tg_log_error "Nothing to search for. Usage: tg task search <words...>"
        return "$TG_EXIT_USAGE"
    fi
    tg_validate_positive_int "$limit_val" "limit" || return $?

    local joined
    joined="$(IFS=$'\x1f'; printf '%s' "${terms[*]}")"

    # Open tasks first, since those are usually what you are looking for.
    _tg_task_query_table \
        "" "" "" "$include_all" "$joined" "$limit_val" "" \
        "
        CASE WHEN t.status IN ('pending', 'in_progress') THEN 0 ELSE 1 END ASC,
        CASE t.priority
            WHEN 'critical' THEN 1
            WHEN 'high' THEN 2
            WHEN 'medium' THEN 3
            ELSE 4
        END ASC,
        t.deadline ASC NULLS LAST,
        t.id ASC
        "
}

tg_task_cmd() {
    local subcmd="${1:-list}"
    shift || true

    case "$subcmd" in
        -h|--help|help)
            tg_task_usage
            ;;
        add)      tg_task_add "$@" ;;
        list)     tg_task_list "$@" ;;
        today)    tg_task_today "$@" ;;
        show)     tg_task_show "$@" ;;
        update)   tg_task_update "$@" ;;
        start)    tg_task_start "$@" ;;
        complete|done) tg_task_complete "$@" ;;
        reopen)   tg_task_reopen "$@" ;;
        delete|rm) tg_task_delete "$@" ;;
        overdue)  tg_task_overdue "$@" ;;
        search)   tg_task_search "$@" ;;
        *)
            tg_log_error "Unknown task subcommand: $subcmd"
            tg_task_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
