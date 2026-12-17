#!/usr/bin/env bash
# Task category management module for Terminal Guardian (PostgreSQL + SQLite).

if [[ -n "${_TG_PRODUCTIVITY_CATEGORIES_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_CATEGORIES_LOADED=1

tg_category_usage() {
    cat <<'EOF'
Usage: tg category <subcommand> [options]

Subcommands:
  list              List all categories with task counts
  add <name>        Create a category (or return existing)
  delete <target>   Delete a category by ID or name (-y|--yes to skip prompt)
EOF
}

tg_category_validate_name() {
    local name="$1"
    local trimmed

    tg_validate_non_empty "$name" "category name" || return $?
    trimmed="$(tg_trim "$name")"
    if (( ${#trimmed} > 80 )); then
        tg_log_error "Invalid category name: must be 80 characters or fewer."
        return "$TG_EXIT_VALIDATION"
    fi
}

# Resolve a category name to its numeric ID, creating it if it does not exist.
tg_category_get_or_create_id() {
    local raw_name="$1"
    local name category_id backend

    tg_category_validate_name "$raw_name" || return $?
    name="$(tg_trim "$raw_name")"
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        local q_name
        q_name="$(tg_sqlite_quote "$name")"
        category_id="$(
            tg_db_sqlite_query "
                INSERT OR IGNORE INTO categories (name) VALUES ($q_name);
                SELECT id FROM categories WHERE LOWER(name) = LOWER($q_name) LIMIT 1;
            " -noheader
        )" || return $?
    else
        category_id="$(
            tg_db_query "
                WITH existing AS (
                    SELECT id FROM categories WHERE LOWER(name) = LOWER(:'cat_name') LIMIT 1
                ),
                inserted AS (
                    INSERT INTO categories (name)
                    SELECT :'cat_name'
                    WHERE NOT EXISTS (SELECT 1 FROM existing)
                    ON CONFLICT (name) DO NOTHING
                    RETURNING id
                )
                SELECT id FROM inserted
                UNION ALL
                SELECT id FROM existing
                LIMIT 1;
            " -t -A -v cat_name="$name"
        )" || return $?
    fi

    category_id="$(tg_trim "$category_id")"
    if [[ -z "$category_id" ]]; then
        tg_log_error "Failed to resolve category '$name'."
        return "$TG_EXIT_DB"
    fi

    printf '%s' "$category_id"
}

tg_categories_list() {
    local backend output
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        output="$(
            tg_db_sqlite_query "
                SELECT
                    c.id,
                    c.name,
                    COUNT(t.id) AS tasks,
                    SUBSTR(REPLACE(c.created_at, 'T', ' '), 1, 16) AS created_utc
                FROM categories c
                LEFT JOIN tasks t ON t.category_id = c.id
                GROUP BY c.id, c.name, c.created_at
                ORDER BY LOWER(c.name) ASC;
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
            printf 'No categories found.\n'
        else
            printf '%s\n' "$output"
        fi
        return 0
    fi

    output="$(
        tg_db_psql -P "null=(none)" -c "
            SELECT
                c.id,
                c.name,
                COUNT(t.id) AS tasks,
                TO_CHAR(c.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI') AS created_utc
            FROM categories c
            LEFT JOIN tasks t ON t.category_id = c.id
            GROUP BY c.id, c.name, c.created_at
            ORDER BY LOWER(c.name) ASC;
        "
    )" || return $?

    printf '%s\n' "$output"
}

tg_categories_add() {
    local name="${1:-}"
    local trimmed category_id

    if [[ -z "$name" ]]; then
        tg_log_error "Category name is required. Usage: tg category add <name>"
        return "$TG_EXIT_USAGE"
    fi

    tg_category_validate_name "$name" || return $?
    trimmed="$(tg_trim "$name")"
    category_id="$(tg_category_get_or_create_id "$trimmed")" || return $?

    printf 'Category ready: [%s] %s\n' "$category_id" "$trimmed"
}

tg_categories_delete() {
    local target=""
    local auto_yes="false"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -y|--yes)
                auto_yes="true"
                shift
                ;;
            -h|--help)
                cat <<'EOF'
Usage: tg category delete <id_or_name> [-y|--yes]
EOF
                return "$TG_EXIT_OK"
                ;;
            -*)
                tg_log_error "Unknown option for category delete: $1"
                return "$TG_EXIT_USAGE"
                ;;
            *)
                if [[ -n "$target" ]]; then
                    tg_log_error "Unexpected argument: $1"
                    return "$TG_EXIT_USAGE"
                fi
                target="$1"
                shift
                ;;
        esac
    done

    if [[ -z "$target" ]]; then
        tg_log_error "Category ID or name is required. Usage: tg category delete <id_or_name>"
        return "$TG_EXIT_USAGE"
    fi

    local backend row category_id category_name
    tg_db_resolve_backend || return $?
    backend="$_TG_RESOLVED_BACKEND"

    if [[ "$backend" == "sqlite" ]]; then
        if [[ "$target" =~ ^[1-9][0-9]*$ ]]; then
            row="$(
                tg_db_sqlite_query \
                    "SELECT id, name FROM categories WHERE id = ${target} LIMIT 1;" \
                    -noheader -separator $'\x1f'
            )" || return $?
        else
            tg_validate_non_empty "$target" "category name" || return $?
            local q_target
            q_target="$(tg_sqlite_quote "$(tg_trim "$target")")"
            row="$(
                tg_db_sqlite_query \
                    "SELECT id, name FROM categories WHERE LOWER(name) = LOWER(${q_target}) LIMIT 1;" \
                    -noheader -separator $'\x1f'
            )" || return $?
        fi
    else
        if [[ "$target" =~ ^[1-9][0-9]*$ ]]; then
            row="$(
                tg_db_query \
                    "SELECT id, name FROM categories WHERE id = :'cat_id'::BIGINT LIMIT 1;" \
                    -t -A -F $'\x1f' -v cat_id="$target"
            )" || return $?
        else
            tg_validate_non_empty "$target" "category name" || return $?
            local trimmed_target
            trimmed_target="$(tg_trim "$target")"
            row="$(
                tg_db_query \
                    "SELECT id, name FROM categories WHERE LOWER(name) = LOWER(:'cat_name') LIMIT 1;" \
                    -t -A -F $'\x1f' -v cat_name="$trimmed_target"
            )" || return $?
        fi
    fi

    if [[ -z "$row" ]]; then
        tg_log_error "Category not found: $target"
        return "$TG_EXIT_ERROR"
    fi

    IFS=$'\x1f' read -r category_id category_name <<< "$row"

    if [[ "$auto_yes" != "true" ]]; then
        if ! tg_confirm "Delete category [$category_id] '$category_name'? Associated tasks will be kept without a category."; then
            printf 'Cancelled.\n'
            return "$TG_EXIT_OK"
        fi
    fi

    if [[ "$backend" == "sqlite" ]]; then
        tg_db_sqlite_query "DELETE FROM categories WHERE id = ${category_id};" >/dev/null || return $?
    else
        tg_db_query \
            "DELETE FROM categories WHERE id = :'cat_id'::BIGINT;" \
            -v cat_id="$category_id" >/dev/null || return $?
    fi

    printf 'Deleted category [%s] %s.\n' "$category_id" "$category_name"
}

tg_category_cmd() {
    local subcmd="${1:-list}"
    shift || true

    case "$subcmd" in
        -h|--help|help)
            tg_category_usage
            ;;
        list)
            tg_categories_list "$@"
            ;;
        add)
            tg_categories_add "$@"
            ;;
        delete|rm)
            tg_categories_delete "$@"
            ;;
        *)
            tg_log_error "Unknown category subcommand: $subcmd"
            tg_category_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
