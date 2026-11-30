#!/usr/bin/env bash
# Dual-backend database manager for Terminal Guardian (PostgreSQL + SQLite fallback & sync).

if [[ -n "${_TG_CORE_DATABASE_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_DATABASE_LOADED=1

_TG_RESOLVED_BACKEND=""
_TG_AUTO_SYNC_DONE="false"

_tg_db_default_root_dir() {
    local root_dir="${TG_ROOT_DIR:-}"
    if [[ -z "$root_dir" ]]; then
        local script_dir
        script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        root_dir="$(cd "$script_dir/../.." && pwd)"
    fi
    printf '%s' "$root_dir"
}

_tg_db_default_env_file() {
    printf '%s/.env' "$(_tg_db_default_root_dir)"
}

_tg_db_assign_env_key() {
    local key="$1"
    local val="$2"

    case "$key" in
        TG_DB_BACKEND|DB_BACKEND)   TG_DB_BACKEND="$val" ;;
        TG_SQLITE_PATH|SQLITE_PATH) TG_SQLITE_PATH="$val" ;;
        TG_DB_HOST|DB_HOST)         TG_DB_HOST="$val" ;;
        TG_DB_PORT|DB_PORT)         TG_DB_PORT="$val" ;;
        TG_DB_NAME|DB_NAME)         TG_DB_NAME="$val" ;;
        TG_DB_USER|DB_USER)         TG_DB_USER="$val" ;;
        TG_DB_PASSWORD|DB_PASSWORD|PGPASSWORD)
            TG_DB_PASSWORD="$val"
            ;;
        TG_DATABASE_URL|DATABASE_URL)
            TG_DATABASE_URL="$val"
            ;;
        *) ;;
    esac
}

# Safely load database settings from the project .env file without eval/source.
tg_db_load_env() {
    local env_file="${1:-${TG_ENV_FILE:-$(_tg_db_default_env_file)}}"
    [[ -f "$env_file" ]] || return 0

    local line key val
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="$(tg_trim "$line")"
        [[ -z "$line" || "$line" == \#* ]] && continue
        line="${line#export }"
        line="$(tg_trim "$line")"
        if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            val="${BASH_REMATCH[2]}"
            val="$(tg_trim "$val")"
            if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then
                val="${BASH_REMATCH[1]}"
            fi
            _tg_db_assign_env_key "$key" "$val"
        fi
    done < "$env_file"
}

_tg_db_refresh_env() {
    if [[ "${TG_CONFIG_OVERRIDE_ACTIVE:-false}" != "true" ]]; then
        tg_db_load_env
    fi
}

# ---------------------------------------------------------------------------
# PostgreSQL helpers
# ---------------------------------------------------------------------------

_tg_db_pg_conn_args() {
    local -n out_args=$1
    out_args=()
    if [[ -n "${TG_DATABASE_URL:-}" ]]; then
        out_args+=("$TG_DATABASE_URL")
    else
        out_args+=(
            -h "${TG_DB_HOST:-localhost}"
            -p "${TG_DB_PORT:-5432}"
            -U "${TG_DB_USER:-postgres}"
            -d "${TG_DB_NAME:-terminal_guardian}"
        )
    fi
}

tg_db_pg_probe() {
    command -v psql >/dev/null 2>&1 || return 1
    _tg_db_refresh_env

    local -a conn_args=()
    _tg_db_pg_conn_args conn_args

    if [[ -n "${TG_DB_PASSWORD:-}" ]]; then
        PGPASSWORD="$TG_DB_PASSWORD" PGCONNECT_TIMEOUT=2 \
            psql "${conn_args[@]}" -v ON_ERROR_STOP=1 -X -q -t -A -c "SELECT 1;" </dev/null >/dev/null 2>&1
    else
        PGCONNECT_TIMEOUT=2 \
            psql "${conn_args[@]}" -v ON_ERROR_STOP=1 -X -q -t -A -c "SELECT 1;" </dev/null >/dev/null 2>&1
    fi
}

tg_db_psql() {
    tg_require_cmd psql || return $?
    _tg_db_refresh_env

    local -a conn_args=()
    _tg_db_pg_conn_args conn_args

    local rc=0
    if [[ -n "${TG_DB_PASSWORD:-}" ]]; then
        PGPASSWORD="$TG_DB_PASSWORD" psql "${conn_args[@]}" -v ON_ERROR_STOP=1 -X -q "$@" || rc=$?
    else
        psql "${conn_args[@]}" -v ON_ERROR_STOP=1 -X -q "$@" || rc=$?
    fi

    if (( rc != 0 )); then
        tg_log_error "Database command failed."
        return "$TG_EXIT_DB"
    fi
}

# Execute PostgreSQL SQL via stdin (-f -) so psql interpolates -v :'var' bindings.
tg_db_query() {
    local sql="$1"
    shift
    tg_db_psql "$@" -f - <<< "$sql"
}

# ---------------------------------------------------------------------------
# SQLite helpers (offline/fallback local database)
# ---------------------------------------------------------------------------

tg_sqlite_path() {
    local data_dir="${TG_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/terminal-guardian}"
    printf '%s' "${TG_SQLITE_PATH:-$data_dir/terminal_guardian.db}"
}

tg_sqlite_quote() {
    local val="$1"
    val="${val//\'/\'\'}"
    printf "'%s'" "$val"
}

tg_sqlite_nullable() {
    local val="$1"
    if [[ -z "$val" ]]; then
        printf 'NULL'
    else
        tg_sqlite_quote "$val"
    fi
}

tg_sqlite_init() {
    tg_require_cmd sqlite3 || return $?

    local db_path db_dir schema_file is_new="false"
    db_path="$(tg_sqlite_path)"
    db_dir="$(dirname "$db_path")"
    mkdir -p "$db_dir"
    [[ ! -f "$db_path" ]] && is_new="true"

    schema_file="$(_tg_db_default_root_dir)/database/sqlite_schema.sql"
    if [[ ! -f "$schema_file" ]]; then
        tg_log_error "SQLite schema file not found: $schema_file"
        return "$TG_EXIT_ERROR"
    fi

    if ! sqlite3 -bail "$db_path" < "$schema_file"; then
        tg_log_error "Failed to initialize SQLite database: $db_path"
        return "$TG_EXIT_DB"
    fi

    if [[ "$is_new" == "true" ]]; then
        chmod 600 "$db_path" 2>/dev/null || true
        tg_log_info "Initialized local SQLite database: $db_path"
    fi
}

tg_db_sqlite_raw() {
    tg_require_cmd sqlite3 || return $?
    local db_path
    db_path="$(tg_sqlite_path)"
    if [[ ! -f "$db_path" ]]; then
        tg_sqlite_init || return $?
    fi

    local sql="$1"
    shift
    if ! sqlite3 -bail "$@" "$db_path" <<< $'PRAGMA foreign_keys = ON;\n'"$sql"; then
        tg_log_error "SQLite command failed."
        return "$TG_EXIT_DB"
    fi
}

tg_db_sqlite_query() {
    tg_sqlite_init || return $?
    tg_db_sqlite_raw "$@"
}

# ---------------------------------------------------------------------------
# Backend resolution & SQLite -> PostgreSQL sync
# ---------------------------------------------------------------------------

tg_db_reset_backend_cache() {
    _TG_RESOLVED_BACKEND=""
    _TG_AUTO_SYNC_DONE="false"
}

_tg_db_sqlite_pending_count() {
    local db_path
    db_path="$(tg_sqlite_path)"
    [[ -f "$db_path" ]] || { printf '0'; return 0; }
    command -v sqlite3 >/dev/null 2>&1 || { printf '0'; return 0; }

    local cnt
    cnt="$(
        sqlite3 -noheader "$db_path" "
            SELECT
                COALESCE((SELECT COUNT(*) FROM categories WHERE synced_at IS NULL), 0) +
                COALESCE((SELECT COUNT(*) FROM tasks WHERE synced_at IS NULL), 0) +
                COALESCE((SELECT COUNT(*) FROM focus_sessions WHERE synced_at IS NULL), 0) +
                COALESCE((SELECT COUNT(*) FROM alert_events WHERE synced_at IS NULL), 0);
        " 2>/dev/null || printf '0'
    )"
    printf '%s' "${cnt:-0}"
}

_tg_db_auto_sync_if_needed() {
    [[ "$_TG_AUTO_SYNC_DONE" == "true" ]] && return 0
    _TG_AUTO_SYNC_DONE="true"

    local pending
    pending="$(_tg_db_sqlite_pending_count)"
    if [[ "$pending" =~ ^[1-9][0-9]*$ ]]; then
        tg_db_sync --quiet || tg_log_warn "Auto-sync from SQLite to PostgreSQL encountered an error; run 'tg db sync' to retry."
    fi
}

tg_db_backend() {
    _tg_db_refresh_env

    if [[ -n "$_TG_RESOLVED_BACKEND" ]]; then
        printf '%s' "$_TG_RESOLVED_BACKEND"
        return 0
    fi

    local mode="${TG_DB_BACKEND:-auto}"
    case "${mode,,}" in
        sqlite)
            tg_sqlite_init || return $?
            _TG_RESOLVED_BACKEND="sqlite"
            ;;
        postgres|postgresql)
            if ! tg_db_pg_probe; then
                tg_log_error "PostgreSQL is unreachable (${TG_DB_USER:-postgres}@${TG_DB_HOST:-localhost}:${TG_DB_PORT:-5432}/${TG_DB_NAME:-terminal_guardian})."
                return "$TG_EXIT_DB"
            fi
            _TG_RESOLVED_BACKEND="postgres"
            ;;
        auto|"")
            if tg_db_pg_probe; then
                _TG_RESOLVED_BACKEND="postgres"
                _tg_db_auto_sync_if_needed
            else
                tg_sqlite_init || return $?
                _TG_RESOLVED_BACKEND="sqlite"
            fi
            ;;
        *)
            tg_log_error "Invalid TG_DB_BACKEND '$mode': expected auto, postgres, or sqlite."
            return "$TG_EXIT_VALIDATION"
            ;;
    esac

    printf '%s' "$_TG_RESOLVED_BACKEND"
}

tg_db_sync() {
    local quiet="false"
    [[ "${1:-}" == "--quiet" ]] && quiet="true"

    _tg_db_refresh_env
    if ! tg_db_pg_probe; then
        tg_log_error "Cannot sync: PostgreSQL is unreachable."
        return "$TG_EXIT_DB"
    fi

    local db_path
    db_path="$(tg_sqlite_path)"
    if [[ ! -f "$db_path" ]]; then
        [[ "$quiet" != "true" ]] && printf 'No local SQLite database at %s; nothing to sync.\n' "$db_path"
        return 0
    fi

    tg_require_cmd sqlite3 || return $?

    local pending
    pending="$(_tg_db_sqlite_pending_count)"
    if [[ ! "$pending" =~ ^[1-9][0-9]*$ ]]; then
        [[ "$quiet" != "true" ]] && printf 'Already in sync (0 pending offline records).\n'
        return 0
    fi

    # Ensure PostgreSQL tables exist before syncing
    local has_tasks
    has_tasks="$(tg_db_psql -t -A -c "SELECT CASE WHEN to_regclass('public.tasks') IS NOT NULL THEN '1' ELSE '0' END;")" || return $?
    if [[ "$has_tasks" != "1" ]]; then
        tg_db_migrate "$(_tg_db_default_root_dir)/database/migrations" >/dev/null || return $?
    fi

    local cat_count=0 task_count=0 focus_count=0 alert_count=0

    # 1. Sync categories
    local cat_rows sq_cid sq_cname sq_ccreated pg_cid
    cat_rows="$(
        tg_db_sqlite_raw "
            SELECT id, REPLACE(name, char(10), ' '), created_at
            FROM categories
            WHERE synced_at IS NULL
            ORDER BY id ASC;
        " -noheader -separator $'\x1f'
    )" || return $?

    while IFS=$'\x1f' read -r sq_cid sq_cname sq_ccreated; do
        [[ -z "$sq_cid" ]] && continue
        pg_cid="$(
            tg_db_query "
                WITH existing AS (
                    SELECT id FROM categories WHERE LOWER(name) = LOWER(:'cat_name') LIMIT 1
                ),
                inserted AS (
                    INSERT INTO categories (name, created_at)
                    SELECT :'cat_name', :'created_at'::TIMESTAMPTZ
                    WHERE NOT EXISTS (SELECT 1 FROM existing)
                    ON CONFLICT (name) DO NOTHING
                    RETURNING id
                )
                SELECT id FROM inserted UNION ALL SELECT id FROM existing LIMIT 1;
            " -t -A -v cat_name="$sq_cname" -v created_at="$sq_ccreated"
        )" || return $?
        pg_cid="$(tg_trim "$pg_cid")"
        tg_db_sqlite_raw "
            UPDATE categories
            SET pg_id = ${pg_cid:-NULL},
                synced_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
            WHERE id = ${sq_cid};
        " >/dev/null || return $?
        cat_count=$(( cat_count + 1 ))
    done <<< "$cat_rows"

    # 2. Sync tasks
    local task_rows sq_tid sq_tcat_pg sq_title sq_desc sq_prio sq_stat sq_dead sq_est sq_tcre sq_tupd sq_tcmp pg_tid
    task_rows="$(
        tg_db_sqlite_raw "
            SELECT
                t.id,
                COALESCE(c.pg_id, ''),
                REPLACE(t.title, char(10), ' '),
                REPLACE(REPLACE(COALESCE(t.description, ''), char(10), '__TG_NL__'), char(13), ''),
                t.priority,
                t.status,
                COALESCE(t.deadline, ''),
                COALESCE(t.estimated_minutes, ''),
                t.created_at,
                t.updated_at,
                COALESCE(t.completed_at, '')
            FROM tasks t
            LEFT JOIN categories c ON c.id = t.category_id
            WHERE t.synced_at IS NULL
            ORDER BY t.id ASC;
        " -noheader -separator $'\x1f'
    )" || return $?

    while IFS=$'\x1f' read -r sq_tid sq_tcat_pg sq_title sq_desc sq_prio sq_stat sq_dead sq_est sq_tcre sq_tupd sq_tcmp; do
        [[ -z "$sq_tid" ]] && continue
        sq_desc="${sq_desc//__TG_NL__/$'\n'}"
        pg_tid="$(
            tg_db_query "
                INSERT INTO tasks (
                    category_id, title, description, priority, status,
                    deadline, estimated_minutes, created_at, updated_at, completed_at
                )
                VALUES (
                    NULLIF(:'cat_id', '')::BIGINT,
                    :'title',
                    NULLIF(:'desc', ''),
                    :'prio',
                    :'stat',
                    NULLIF(:'dead', '')::TIMESTAMPTZ,
                    NULLIF(:'est', '')::INTEGER,
                    :'cre'::TIMESTAMPTZ,
                    :'upd'::TIMESTAMPTZ,
                    NULLIF(:'cmp', '')::TIMESTAMPTZ
                )
                RETURNING id;
            " -t -A \
                -v cat_id="$sq_tcat_pg" \
                -v title="$sq_title" \
                -v desc="$sq_desc" \
                -v prio="$sq_prio" \
                -v stat="$sq_stat" \
                -v dead="$sq_dead" \
                -v est="$sq_est" \
                -v cre="$sq_tcre" \
                -v upd="$sq_tupd" \
                -v cmp="$sq_tcmp"
        )" || return $?
        pg_tid="$(tg_trim "$pg_tid")"
        tg_db_sqlite_raw "
            UPDATE tasks
            SET pg_id = ${pg_tid:-NULL},
                synced_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
            WHERE id = ${sq_tid};
        " >/dev/null || return $?
        task_count=$(( task_count + 1 ))
    done <<< "$task_rows"

    # 3. Sync focus_sessions
    local focus_rows sq_fid sq_ftask_pg sq_fstart sq_fend sq_fplan sq_fact sq_fstat sq_fnotes
    focus_rows="$(
        tg_db_sqlite_raw "
            SELECT
                f.id,
                COALESCE(t.pg_id, ''),
                f.started_at,
                COALESCE(f.ended_at, ''),
                f.planned_minutes,
                COALESCE(f.actual_seconds, ''),
                f.status,
                REPLACE(REPLACE(COALESCE(f.notes, ''), char(10), '__TG_NL__'), char(13), '')
            FROM focus_sessions f
            LEFT JOIN tasks t ON t.id = f.task_id
            WHERE f.synced_at IS NULL
            ORDER BY f.id ASC;
        " -noheader -separator $'\x1f'
    )" || return $?

    while IFS=$'\x1f' read -r sq_fid sq_ftask_pg sq_fstart sq_fend sq_fplan sq_fact sq_fstat sq_fnotes; do
        [[ -z "$sq_fid" ]] && continue
        sq_fnotes="${sq_fnotes//__TG_NL__/$'\n'}"
        tg_db_query "
            INSERT INTO focus_sessions (
                task_id, started_at, ended_at, planned_minutes, actual_seconds, status, notes
            )
            VALUES (
                NULLIF(:'task_id', '')::BIGINT,
                :'started_at'::TIMESTAMPTZ,
                NULLIF(:'ended_at', '')::TIMESTAMPTZ,
                :'planned_minutes'::INTEGER,
                NULLIF(:'actual_seconds', '')::INTEGER,
                :'status',
                NULLIF(:'notes', '')
            );
        " -v task_id="$sq_ftask_pg" \
          -v started_at="$sq_fstart" \
          -v ended_at="$sq_fend" \
          -v planned_minutes="$sq_fplan" \
          -v actual_seconds="$sq_fact" \
          -v status="$sq_fstat" \
          -v notes="$sq_fnotes" >/dev/null || return $?
        tg_db_sqlite_raw "
            UPDATE focus_sessions
            SET synced_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
            WHERE id = ${sq_fid};
        " >/dev/null || return $?
        focus_count=$(( focus_count + 1 ))
    done <<< "$focus_rows"

    # 4. Sync alert_events
    local alert_rows sq_aid sq_atype sq_asev sq_amsg sq_amval sq_atval sq_acre sq_aack
    alert_rows="$(
        tg_db_sqlite_raw "
            SELECT
                id,
                alert_type,
                severity,
                REPLACE(REPLACE(message, char(10), '__TG_NL__'), char(13), ''),
                COALESCE(metric_value, ''),
                COALESCE(threshold_value, ''),
                created_at,
                COALESCE(acknowledged_at, '')
            FROM alert_events
            WHERE synced_at IS NULL
            ORDER BY id ASC;
        " -noheader -separator $'\x1f'
    )" || return $?

    while IFS=$'\x1f' read -r sq_aid sq_atype sq_asev sq_amsg sq_amval sq_atval sq_acre sq_aack; do
        [[ -z "$sq_aid" ]] && continue
        sq_amsg="${sq_amsg//__TG_NL__/$'\n'}"
        tg_db_query "
            INSERT INTO alert_events (
                alert_type, severity, message, metric_value, threshold_value, created_at, acknowledged_at
            )
            VALUES (
                :'atype',
                :'asev',
                :'amsg',
                NULLIF(:'amval', '')::NUMERIC,
                NULLIF(:'atval', '')::NUMERIC,
                :'acre'::TIMESTAMPTZ,
                NULLIF(:'aack', '')::TIMESTAMPTZ
            );
        " -v atype="$sq_atype" \
          -v asev="$sq_asev" \
          -v amsg="$sq_amsg" \
          -v amval="$sq_amval" \
          -v atval="$sq_atval" \
          -v acre="$sq_acre" \
          -v aack="$sq_aack" >/dev/null || return $?
        tg_db_sqlite_raw "
            UPDATE alert_events
            SET synced_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
            WHERE id = ${sq_aid};
        " >/dev/null || return $?
        alert_count=$(( alert_count + 1 ))
    done <<< "$alert_rows"

    if [[ "$quiet" != "true" ]]; then
        printf 'Synced to PostgreSQL: %d categories, %d tasks, %d focus sessions, %d alerts.\n' \
            "$cat_count" "$task_count" "$focus_count" "$alert_count"
    else
        tg_log_info "Auto-synced offline SQLite data to PostgreSQL ($cat_count categories, $task_count tasks, $focus_count focus sessions, $alert_count alerts)."
    fi
}

# ---------------------------------------------------------------------------
# Database management commands (tg db ...)
# ---------------------------------------------------------------------------

tg_db_check() {
    _tg_db_refresh_env
    local mode="${TG_DB_BACKEND:-auto}"

    if [[ "${mode,,}" == "sqlite" ]]; then
        tg_sqlite_init || return $?
        tg_log_info "Using local SQLite database: $(tg_sqlite_path)"
        return 0
    fi

    if [[ "${mode,,}" == "auto" ]] && ! tg_db_pg_probe; then
        tg_sqlite_init || return $?
        tg_log_info "PostgreSQL unreachable; auto-using local SQLite: $(tg_sqlite_path)"
        return 0
    fi

    tg_log_info "Checking PostgreSQL connection (${TG_DB_USER}@${TG_DB_HOST}:${TG_DB_PORT}/${TG_DB_NAME})..."
    tg_db_psql -t -A -c "SELECT 1;" >/dev/null
}

tg_db_ensure_migrations_table() {
    tg_db_psql -c "
        CREATE TABLE IF NOT EXISTS schema_migrations (
            version VARCHAR(255) PRIMARY KEY,
            applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
        );
    "
}

tg_db_migrate() {
    local migrations_dir="${1:-$(_tg_db_default_root_dir)/database/migrations}"
    local backend
    backend="$(tg_db_backend)" || return $?

    if [[ "$backend" == "sqlite" ]]; then
        tg_sqlite_init || return $?
        printf 'SQLite schema ready at %s.\n' "$(tg_sqlite_path)"
        return 0
    fi

    if [[ ! -d "$migrations_dir" ]]; then
        tg_log_error "Migrations directory not found: $migrations_dir"
        return "$TG_EXIT_ERROR"
    fi

    tg_db_ensure_migrations_table || return $?

    local file version already_applied
    local count=0
    for file in "$migrations_dir"/*.sql; do
        [[ -e "$file" ]] || continue
        version="$(basename "$file")"
        already_applied="$(
            tg_db_query \
                "SELECT 1 FROM schema_migrations WHERE version = :'migration_version' LIMIT 1;" \
                -t -A -v migration_version="$version"
        )" || return $?
        if [[ "$already_applied" == "1" ]]; then
            tg_log_debug "Migration already applied: $version"
            continue
        fi

        tg_log_info "Applying migration: $version"
        {
            cat "$file"
            printf "\nINSERT INTO schema_migrations (version) VALUES (:'migration_version');\n"
        } | tg_db_psql -1 -v migration_version="$version" -f - || return $?
        count=$((count + 1))
    done

    printf 'Migrations complete (%d applied).\n' "$count"
}

tg_db_status() {
    local backend
    backend="$(tg_db_backend)" || return $?
    local pending
    pending="$(_tg_db_sqlite_pending_count)"

    printf 'Active backend : %s\n' "$backend"
    printf 'SQLite path    : %s (pending sync: %s)\n' "$(tg_sqlite_path)" "$pending"

    if [[ "$backend" == "sqlite" ]]; then
        tg_db_sqlite_query "
            SELECT 'categories' AS table_name, COUNT(*) AS rows FROM categories
            UNION ALL SELECT 'tasks', COUNT(*) FROM tasks
            UNION ALL SELECT 'focus_sessions', COUNT(*) FROM focus_sessions
            UNION ALL SELECT 'alert_events', COUNT(*) FROM alert_events;
        " -header -column
        return 0
    fi

    tg_db_ensure_migrations_table || return $?
    tg_db_psql -c "SELECT version, applied_at FROM schema_migrations ORDER BY version ASC;"
}

tg_db_cmd() {
    local subcmd="${1:-status}"
    shift || true

    case "$subcmd" in
        check)
            tg_db_check || return $?
            local backend
            backend="$(tg_db_backend)" || return $?
            if [[ "$backend" == "sqlite" ]]; then
                printf 'SQLite fallback OK (%s).\n' "$(tg_sqlite_path)"
            else
                printf 'PostgreSQL connection OK.\n'
            fi
            ;;
        migrate)
            tg_db_migrate "$@"
            ;;
        sync)
            tg_db_sync "$@"
            ;;
        status)
            tg_db_status
            ;;
        -h|--help|help)
            cat <<'EOF'
Usage: tg db <subcommand>

Subcommands:
  check      Verify database connection (falls back to SQLite in auto mode)
  migrate    Apply PostgreSQL migrations (or initialize SQLite schema)
  sync       Sync offline SQLite records into PostgreSQL
  status     Show active backend, SQLite sync state, and migrations
EOF
            ;;
        *)
            tg_log_error "Unknown db subcommand: $subcmd"
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
