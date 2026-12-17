#!/usr/bin/env bash
# Dual-backend database manager for Terminal Guardian (PostgreSQL + SQLite fallback & sync).

if [[ -n "${_TG_CORE_DATABASE_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_DATABASE_LOADED=1

_TG_RESOLVED_BACKEND=""
_TG_AUTO_SYNC_DONE="false"
_TG_DB_ENV_LOADED="false"
_TG_SQLITE_READY_PATH=""
_TG_PG_APPLIED_MIGRATIONS=""

_tg_db_default_root_dir() {
    local root_dir="${TG_ROOT_DIR:-}"
    if [[ -z "$root_dir" ]]; then
        local script_dir
        script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        root_dir="$(cd "$script_dir/../.." && pwd)"
    fi
    printf '%s' "$root_dir"
}

# .env lookup order: $TG_ENV_FILE, <project root>/.env, <config dir>/.env
_tg_db_default_env_file() {
    local root_env
    root_env="$(_tg_db_default_root_dir)/.env"
    if [[ -f "$root_env" ]]; then
        printf '%s' "$root_env"
    else
        printf '%s/.env' "${TG_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/terminal-guardian}"
    fi
}

_tg_db_set_unless_env() {
    local key="$1" val="$2"
    if declare -F tg_config_is_env_preset >/dev/null 2>&1 && tg_config_is_env_preset "$key"; then
        return 0
    fi
    printf -v "$key" '%s' "$val"
}

_tg_db_assign_env_key() {
    local key="$1"
    local val="$2"

    case "$key" in
        TG_DB_BACKEND|DB_BACKEND)   _tg_db_set_unless_env TG_DB_BACKEND "$val" ;;
        TG_SQLITE_PATH|SQLITE_PATH) _tg_db_set_unless_env TG_SQLITE_PATH "$val" ;;
        TG_DB_HOST|DB_HOST)         _tg_db_set_unless_env TG_DB_HOST "$val" ;;
        TG_DB_PORT|DB_PORT)         _tg_db_set_unless_env TG_DB_PORT "$val" ;;
        TG_DB_NAME|DB_NAME)         _tg_db_set_unless_env TG_DB_NAME "$val" ;;
        TG_DB_USER|DB_USER)         _tg_db_set_unless_env TG_DB_USER "$val" ;;
        TG_DB_PASSWORD|DB_PASSWORD|PGPASSWORD)
            _tg_db_set_unless_env TG_DB_PASSWORD "$val"
            ;;
        TG_DATABASE_URL|DATABASE_URL)
            _tg_db_set_unless_env TG_DATABASE_URL "$val"
            ;;
        *) ;;
    esac
}

# Safely load database settings from a .env file without eval/source.
# Variables exported in the environment always win over the file.
# The file is $TG_ENV_FILE when set, otherwise the default location.
tg_db_load_env() {
    local env_file="${TG_ENV_FILE:-$(_tg_db_default_env_file)}"
    _TG_DB_ENV_LOADED="true"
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

# Load .env once per process (skipped when --config was given explicitly).
_tg_db_refresh_env() {
    [[ "$_TG_DB_ENV_LOADED" == "true" ]] && return 0
    if [[ "${TG_CONFIG_OVERRIDE_ACTIVE:-false}" != "true" ]]; then
        tg_db_load_env
    fi
    _TG_DB_ENV_LOADED="true"
}

# Make PostgreSQL sessions use the local time zone so CURRENT_DATE, ::date and
# TO_CHAR agree with what the user sees on their clock.
_tg_db_local_tz() {
    if [[ -n "${TZ:-}" ]]; then
        printf '%s' "${TZ#:}"
        return 0
    fi
    local link
    link="$(readlink -f /etc/localtime 2>/dev/null)" || return 0
    if [[ "$link" == */zoneinfo/* ]]; then
        link="${link#*/zoneinfo/}"
        link="${link#posix/}"
        link="${link#right/}"
        printf '%s' "$link"
    fi
}
if [[ -z "${PGTZ:-}" ]]; then
    _tg_db_tz_name="$(_tg_db_local_tz)"
    [[ -n "$_tg_db_tz_name" ]] && export PGTZ="$_tg_db_tz_name"
    unset _tg_db_tz_name
fi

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

_tg_db_pg_exec() {
    local -a conn_args=()
    _tg_db_pg_conn_args conn_args
    if [[ -n "${TG_DB_PASSWORD:-}" ]]; then
        PGPASSWORD="$TG_DB_PASSWORD" psql "${conn_args[@]}" "$@"
    else
        psql "${conn_args[@]}" "$@"
    fi
}

# Probe PostgreSQL; on success records the applied migrations list.
tg_db_pg_probe() {
    command -v psql >/dev/null 2>&1 || return 1
    _tg_db_refresh_env

    # A brand-new database has no schema_migrations table yet. PostgreSQL
    # rejects any statement that names a missing table, even inside a CASE
    # branch that never runs, so check for the table first (psql \if) and read
    # it only when it exists. Otherwise a fresh database looked "unreachable"
    # and could never be migrated.
    local out
    out="$(
        PGCONNECT_TIMEOUT=2 _tg_db_pg_exec -v ON_ERROR_STOP=1 -X -q -t -A -f - 2>/dev/null <<'SQL'
SELECT to_regclass('public.schema_migrations') IS NOT NULL AS tg_has_migrations \gset
\if :tg_has_migrations
SELECT 'ok:' || COALESCE(string_agg(version, ',' ORDER BY version), '') FROM schema_migrations;
\else
SELECT 'ok:';
\endif
SQL
    )" || return 1
    out="$(tg_trim "$out")"
    [[ "$out" == ok:* ]] || out="ok:"
    _TG_PG_APPLIED_MIGRATIONS="${out#ok:}"
    return 0
}

tg_db_psql() {
    tg_require_cmd psql || return $?
    _tg_db_refresh_env

    local rc=0
    PGCONNECT_TIMEOUT="${PGCONNECT_TIMEOUT:-5}" _tg_db_pg_exec -v ON_ERROR_STOP=1 -X -q "$@" || rc=$?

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

_tg_sqlite_exec() {
    local db_path="$1"
    shift
    sqlite3 -bail -cmd '.timeout 5000' "$@" "$db_path"
}

# Add a column to an existing SQLite table when an older database lacks it.
_tg_sqlite_ensure_column() {
    local db_path="$1" table="$2" column="$3" decl="$4"
    local cols
    cols="$(_tg_sqlite_exec "$db_path" -noheader <<< "SELECT name FROM pragma_table_info('$table');")" || return $?
    if ! grep -qx "$column" <<< "$cols"; then
        _tg_sqlite_exec "$db_path" <<< "ALTER TABLE $table ADD COLUMN $column $decl;" || return $?
    fi
}

tg_sqlite_init() {
    tg_require_cmd sqlite3 || return $?

    local db_path db_dir schema_file is_new="false"
    db_path="$(tg_sqlite_path)"
    if [[ "$_TG_SQLITE_READY_PATH" == "$db_path" && -f "$db_path" ]]; then
        return 0
    fi

    db_dir="$(dirname "$db_path")"
    mkdir -p "$db_dir"
    [[ ! -f "$db_path" ]] && is_new="true"

    schema_file="$(_tg_db_default_root_dir)/database/sqlite_schema.sql"
    if [[ ! -f "$schema_file" ]]; then
        tg_log_error "SQLite schema file not found: $schema_file"
        return "$TG_EXIT_ERROR"
    fi

    if ! _tg_sqlite_exec "$db_path" < "$schema_file"; then
        tg_log_error "Failed to initialize SQLite database: $db_path"
        return "$TG_EXIT_DB"
    fi

    # Upgrade databases created by older versions.
    _tg_sqlite_ensure_column "$db_path" reminders synced_at "TEXT" || return "$TG_EXIT_DB"
    _tg_sqlite_ensure_column "$db_path" reminders pg_id "INTEGER" || return "$TG_EXIT_DB"
    _tg_sqlite_ensure_column "$db_path" alert_events pg_id "INTEGER" || return "$TG_EXIT_DB"
    _tg_sqlite_exec "$db_path" <<'SQL' || return "$TG_EXIT_DB"
CREATE TRIGGER IF NOT EXISTS trg_reminders_mark_dirty
AFTER UPDATE OF task_id, message, remind_at, is_sent ON reminders
WHEN OLD.synced_at IS NOT NULL
BEGIN
    UPDATE reminders SET synced_at = NULL WHERE id = NEW.id;
END;
CREATE TRIGGER IF NOT EXISTS trg_reminders_tombstone
AFTER DELETE ON reminders
WHEN OLD.pg_id IS NOT NULL
BEGIN
    INSERT INTO sync_deletions (table_name, pg_id) VALUES ('reminders', OLD.pg_id);
END;
CREATE TRIGGER IF NOT EXISTS trg_alerts_mark_dirty
AFTER UPDATE OF acknowledged_at ON alert_events
WHEN OLD.synced_at IS NOT NULL
BEGIN
    UPDATE alert_events SET synced_at = NULL WHERE id = NEW.id;
END;
SQL

    if [[ "$is_new" == "true" ]]; then
        chmod 600 "$db_path" 2>/dev/null || true
        tg_log_info "Initialized local SQLite database: $db_path"
    fi
    _TG_SQLITE_READY_PATH="$db_path"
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
    if ! _tg_sqlite_exec "$db_path" "$@" <<< $'PRAGMA foreign_keys = ON;\n'"$sql"; then
        tg_log_error "SQLite command failed."
        return "$TG_EXIT_DB"
    fi
}

tg_db_sqlite_query() {
    tg_sqlite_init || return $?
    tg_db_sqlite_raw "$@"
}

# ---------------------------------------------------------------------------
# Backend resolution & generic helpers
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
        _tg_sqlite_exec "$db_path" -noheader <<'SQL' 2>/dev/null || printf '0'
SELECT
    COALESCE((SELECT COUNT(*) FROM categories WHERE synced_at IS NULL), 0) +
    COALESCE((SELECT COUNT(*) FROM tasks WHERE synced_at IS NULL), 0) +
    COALESCE((SELECT COUNT(*) FROM focus_sessions WHERE synced_at IS NULL AND status <> 'running'), 0) +
    COALESCE((SELECT COUNT(*) FROM alert_events WHERE synced_at IS NULL), 0) +
    COALESCE((SELECT COUNT(*) FROM reminders WHERE synced_at IS NULL), 0) +
    COALESCE((SELECT COUNT(*) FROM diary_entries WHERE synced_at IS NULL), 0) +
    COALESCE((SELECT COUNT(*) FROM sync_deletions), 0);
SQL
    )"
    cnt="$(tg_trim "$cnt")"
    [[ "$cnt" =~ ^[0-9]+$ ]] || cnt=0
    printf '%s' "$cnt"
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

# Apply any migration files that PostgreSQL has not seen yet (additive, idempotent).
_tg_db_pg_auto_migrate() {
    local migrations_dir file version missing="false"
    migrations_dir="$(_tg_db_default_root_dir)/database/migrations"
    [[ -d "$migrations_dir" ]] || return 0
    for file in "$migrations_dir"/*.sql; do
        [[ -e "$file" ]] || continue
        version="$(basename "$file")"
        if [[ ",${_TG_PG_APPLIED_MIGRATIONS}," != *",${version},"* ]]; then
            missing="true"
            break
        fi
    done
    [[ "$missing" == "true" ]] || return 0
    tg_log_info "Applying pending PostgreSQL migrations automatically."
    tg_db_migrate "$migrations_dir" >/dev/null
}

# Resolve the active backend into $_TG_RESOLVED_BACKEND in the *current* shell,
# so the result is cached for the rest of the process. Call this before using
# $_TG_RESOLVED_BACKEND; do not call it inside $(...) if you want caching.
tg_db_resolve_backend() {
    _tg_db_refresh_env
    [[ -n "$_TG_RESOLVED_BACKEND" ]] && return 0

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
            _tg_db_pg_auto_migrate || return $?
            ;;
        auto|"")
            if tg_db_pg_probe; then
                _TG_RESOLVED_BACKEND="postgres"
                _tg_db_pg_auto_migrate || tg_log_warn "Automatic migration failed; run 'tg db migrate'."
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
}

# Print the active backend name (postgres|sqlite).
tg_db_backend() {
    tg_db_resolve_backend || return $?
    printf '%s' "$_TG_RESOLVED_BACKEND"
}

# Run a read query on whichever backend is active and print rows as
# \x1f-separated fields without headers.
#   tg_db_select <postgres_sql> <sqlite_sql> [psql -v bindings...]
tg_db_select() {
    local pg_sql="$1" sq_sql="$2"
    shift 2
    tg_db_resolve_backend || return $?
    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
        tg_db_sqlite_query "$sq_sql" -noheader -separator $'\x1f'
    else
        tg_db_query "$pg_sql" -t -A -F $'\x1f' "$@"
    fi
}

# ---------------------------------------------------------------------------
# SQLite -> PostgreSQL sync
# ---------------------------------------------------------------------------

_tg_db_sqlite_mark_synced() {
    local table="$1" sq_id="$2" pg_id="${3:-}"
    local set_pg=""
    [[ "$pg_id" =~ ^[0-9]+$ ]] && set_pg="pg_id = ${pg_id},"
    tg_db_sqlite_raw "
        UPDATE ${table}
        SET ${set_pg} synced_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
        WHERE id = ${sq_id};
    " >/dev/null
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
    tg_sqlite_init || return $?

    local pending
    pending="$(_tg_db_sqlite_pending_count)"
    if [[ ! "$pending" =~ ^[1-9][0-9]*$ ]]; then
        [[ "$quiet" != "true" ]] && printf 'Already in sync (0 pending offline records).\n'
        return 0
    fi

    # Ensure PostgreSQL schema is current before syncing
    local saved_backend="$_TG_RESOLVED_BACKEND"
    _TG_RESOLVED_BACKEND="postgres"
    _tg_db_pg_auto_migrate || { _TG_RESOLVED_BACKEND="$saved_backend"; return "$TG_EXIT_DB"; }
    _TG_RESOLVED_BACKEND="$saved_backend"

    local cat_count=0 task_count=0 focus_count=0 alert_count=0 rem_count=0 diary_count=0 del_count=0
    local sep=$'\x1f'

    # 0. Replay deletions of rows that were previously pushed
    local del_rows sq_did sq_dtable sq_dpg
    del_rows="$(tg_db_sqlite_raw "SELECT id, table_name, pg_id FROM sync_deletions ORDER BY id;" -noheader -separator "$sep")" || return $?
    while IFS="$sep" read -r sq_did sq_dtable sq_dpg; do
        [[ -z "$sq_did" ]] && continue
        case "$sq_dtable" in
            tasks|categories|reminders|diary_entries) ;;
            *) continue ;;
        esac
        tg_db_query "DELETE FROM ${sq_dtable} WHERE id = :'pg_id'::BIGINT;" -v pg_id="$sq_dpg" >/dev/null || return $?
        tg_db_sqlite_raw "DELETE FROM sync_deletions WHERE id = ${sq_did};" >/dev/null || return $?
        del_count=$(( del_count + 1 ))
    done <<< "$del_rows"

    # 1. Categories
    local cat_rows sq_cid sq_cname sq_ccreated pg_cid
    cat_rows="$(
        tg_db_sqlite_raw "
            SELECT id, REPLACE(name, char(10), ' '), created_at
            FROM categories
            WHERE synced_at IS NULL
            ORDER BY id ASC;
        " -noheader -separator "$sep"
    )" || return $?

    while IFS="$sep" read -r sq_cid sq_cname sq_ccreated; do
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
        _tg_db_sqlite_mark_synced categories "$sq_cid" "$(tg_trim "$pg_cid")" || return $?
        cat_count=$(( cat_count + 1 ))
    done <<< "$cat_rows"

    # 2. Tasks (update in place when already pushed, insert otherwise)
    local task_rows sq_tid sq_tpg sq_tcat_pg sq_title sq_desc sq_prio sq_stat sq_dead sq_est sq_tcre sq_tupd sq_tcmp pg_tid
    task_rows="$(
        tg_db_sqlite_raw "
            SELECT
                t.id,
                COALESCE(t.pg_id, ''),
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
        " -noheader -separator "$sep"
    )" || return $?

    while IFS="$sep" read -r sq_tid sq_tpg sq_tcat_pg sq_title sq_desc sq_prio sq_stat sq_dead sq_est sq_tcre sq_tupd sq_tcmp; do
        [[ -z "$sq_tid" ]] && continue
        sq_desc="${sq_desc//__TG_NL__/$'\n'}"
        pg_tid="$(
            tg_db_query "
                WITH upd AS (
                    UPDATE tasks SET
                        category_id = NULLIF(:'cat_id', '')::BIGINT,
                        title = :'title',
                        description = NULLIF(:'desc', ''),
                        priority = :'prio',
                        status = :'stat',
                        deadline = NULLIF(:'dead', '')::TIMESTAMPTZ,
                        estimated_minutes = NULLIF(:'est', '')::INTEGER,
                        updated_at = :'upd'::TIMESTAMPTZ,
                        completed_at = NULLIF(:'cmp', '')::TIMESTAMPTZ
                    WHERE id = NULLIF(:'pg_id', '')::BIGINT
                    RETURNING id
                ),
                ins AS (
                    INSERT INTO tasks (
                        category_id, title, description, priority, status,
                        deadline, estimated_minutes, created_at, updated_at, completed_at
                    )
                    SELECT
                        NULLIF(:'cat_id', '')::BIGINT, :'title', NULLIF(:'desc', ''), :'prio', :'stat',
                        NULLIF(:'dead', '')::TIMESTAMPTZ, NULLIF(:'est', '')::INTEGER,
                        :'cre'::TIMESTAMPTZ, :'upd'::TIMESTAMPTZ, NULLIF(:'cmp', '')::TIMESTAMPTZ
                    WHERE NOT EXISTS (SELECT 1 FROM upd)
                    RETURNING id
                )
                SELECT id FROM upd UNION ALL SELECT id FROM ins;
            " -t -A \
                -v pg_id="$sq_tpg" \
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
        _tg_db_sqlite_mark_synced tasks "$sq_tid" "$(tg_trim "$pg_tid")" || return $?
        task_count=$(( task_count + 1 ))
    done <<< "$task_rows"

    # 3. Finished focus sessions (running ones are synced once they end)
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
            WHERE f.synced_at IS NULL AND f.status <> 'running'
            ORDER BY f.id ASC;
        " -noheader -separator "$sep"
    )" || return $?

    while IFS="$sep" read -r sq_fid sq_ftask_pg sq_fstart sq_fend sq_fplan sq_fact sq_fstat sq_fnotes; do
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
        _tg_db_sqlite_mark_synced focus_sessions "$sq_fid" || return $?
        focus_count=$(( focus_count + 1 ))
    done <<< "$focus_rows"

    # 4. Alert events
    local alert_rows sq_aid sq_apg sq_atype sq_asev sq_amsg sq_amval sq_atval sq_acre sq_aack pg_aid
    alert_rows="$(
        tg_db_sqlite_raw "
            SELECT
                id,
                COALESCE(pg_id, ''),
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
        " -noheader -separator "$sep"
    )" || return $?

    while IFS="$sep" read -r sq_aid sq_apg sq_atype sq_asev sq_amsg sq_amval sq_atval sq_acre sq_aack; do
        [[ -z "$sq_aid" ]] && continue
        sq_amsg="${sq_amsg//__TG_NL__/$'\n'}"
        pg_aid="$(
            tg_db_query "
                WITH upd AS (
                    UPDATE alert_events
                    SET acknowledged_at = NULLIF(:'aack', '')::TIMESTAMPTZ
                    WHERE id = NULLIF(:'pg_id', '')::BIGINT
                    RETURNING id
                ),
                ins AS (
                    INSERT INTO alert_events (
                        alert_type, severity, message, metric_value, threshold_value, created_at, acknowledged_at
                    )
                    SELECT
                        :'atype', :'asev', :'amsg',
                        NULLIF(:'amval', '')::NUMERIC,
                        NULLIF(:'atval', '')::NUMERIC,
                        :'acre'::TIMESTAMPTZ,
                        NULLIF(:'aack', '')::TIMESTAMPTZ
                    WHERE NOT EXISTS (SELECT 1 FROM upd)
                    RETURNING id
                )
                SELECT id FROM upd UNION ALL SELECT id FROM ins;
            " -t -A \
              -v pg_id="$sq_apg" \
              -v atype="$sq_atype" \
              -v asev="$sq_asev" \
              -v amsg="$sq_amsg" \
              -v amval="$sq_amval" \
              -v atval="$sq_atval" \
              -v acre="$sq_acre" \
              -v aack="$sq_aack"
        )" || return $?
        _tg_db_sqlite_mark_synced alert_events "$sq_aid" "$(tg_trim "$pg_aid")" || return $?
        alert_count=$(( alert_count + 1 ))
    done <<< "$alert_rows"

    # 5. Reminders
    local rem_rows sq_rid sq_rpg sq_rtask_pg sq_rmsg sq_rat sq_rsent sq_rcre pg_rid
    rem_rows="$(
        tg_db_sqlite_raw "
            SELECT
                r.id,
                COALESCE(r.pg_id, ''),
                COALESCE(t.pg_id, ''),
                REPLACE(REPLACE(r.message, char(10), '__TG_NL__'), char(13), ''),
                r.remind_at,
                CASE WHEN r.is_sent = 1 THEN 'true' ELSE 'false' END,
                r.created_at
            FROM reminders r
            LEFT JOIN tasks t ON t.id = r.task_id
            WHERE r.synced_at IS NULL
            ORDER BY r.id ASC;
        " -noheader -separator "$sep"
    )" || return $?

    while IFS="$sep" read -r sq_rid sq_rpg sq_rtask_pg sq_rmsg sq_rat sq_rsent sq_rcre; do
        [[ -z "$sq_rid" ]] && continue
        sq_rmsg="${sq_rmsg//__TG_NL__/$'\n'}"
        pg_rid="$(
            tg_db_query "
                WITH upd AS (
                    UPDATE reminders SET
                        task_id = NULLIF(:'task_id', '')::BIGINT,
                        message = :'msg',
                        remind_at = :'rat'::TIMESTAMPTZ,
                        is_sent = :'sent'::BOOLEAN
                    WHERE id = NULLIF(:'pg_id', '')::BIGINT
                    RETURNING id
                ),
                ins AS (
                    INSERT INTO reminders (task_id, message, remind_at, is_sent, created_at)
                    SELECT NULLIF(:'task_id', '')::BIGINT, :'msg', :'rat'::TIMESTAMPTZ, :'sent'::BOOLEAN, :'cre'::TIMESTAMPTZ
                    WHERE NOT EXISTS (SELECT 1 FROM upd)
                    RETURNING id
                )
                SELECT id FROM upd UNION ALL SELECT id FROM ins;
            " -t -A \
              -v pg_id="$sq_rpg" \
              -v task_id="$sq_rtask_pg" \
              -v msg="$sq_rmsg" \
              -v rat="$sq_rat" \
              -v sent="$sq_rsent" \
              -v cre="$sq_rcre"
        )" || return $?
        _tg_db_sqlite_mark_synced reminders "$sq_rid" "$(tg_trim "$pg_rid")" || return $?
        rem_count=$(( rem_count + 1 ))
    done <<< "$rem_rows"

    # 6. Diary entries (one per date: upsert on entry_date)
    local diary_rows sq_did2 sq_ddate sq_dmood sq_dbody sq_dcre sq_dupd pg_did
    diary_rows="$(
        tg_db_sqlite_raw "
            SELECT
                id,
                entry_date,
                COALESCE(CAST(mood AS TEXT), ''),
                REPLACE(REPLACE(body, char(10), '__TG_NL__'), char(13), ''),
                created_at,
                updated_at
            FROM diary_entries
            WHERE synced_at IS NULL
            ORDER BY id ASC;
        " -noheader -separator "$sep"
    )" || return $?

    while IFS="$sep" read -r sq_did2 sq_ddate sq_dmood sq_dbody sq_dcre sq_dupd; do
        [[ -z "$sq_did2" ]] && continue
        sq_dbody="${sq_dbody//__TG_NL__/$'\n'}"
        pg_did="$(
            tg_db_query "
                INSERT INTO diary_entries (entry_date, mood, body, created_at, updated_at)
                VALUES (
                    :'ddate'::DATE,
                    NULLIF(:'dmood', '')::SMALLINT,
                    :'dbody',
                    :'dcre'::TIMESTAMPTZ,
                    :'dupd'::TIMESTAMPTZ
                )
                ON CONFLICT (entry_date) DO UPDATE SET
                    mood = EXCLUDED.mood,
                    body = EXCLUDED.body,
                    updated_at = EXCLUDED.updated_at
                RETURNING id;
            " -t -A \
              -v ddate="$sq_ddate" \
              -v dmood="$sq_dmood" \
              -v dbody="$sq_dbody" \
              -v dcre="$sq_dcre" \
              -v dupd="$sq_dupd"
        )" || return $?
        _tg_db_sqlite_mark_synced diary_entries "$sq_did2" "$(tg_trim "$pg_did")" || return $?
        diary_count=$(( diary_count + 1 ))
    done <<< "$diary_rows"

    if [[ "$quiet" != "true" ]]; then
        printf 'Synced to PostgreSQL: %d categories, %d tasks, %d focus sessions, %d alerts, %d reminders, %d diary entries, %d deletions.\n' \
            "$cat_count" "$task_count" "$focus_count" "$alert_count" "$rem_count" "$diary_count" "$del_count"
    else
        tg_log_info "Auto-synced offline SQLite data to PostgreSQL ($cat_count categories, $task_count tasks, $focus_count focus sessions, $alert_count alerts, $rem_count reminders, $diary_count diary entries, $del_count deletions)."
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
    tg_db_resolve_backend || return $?

    if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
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
        _TG_PG_APPLIED_MIGRATIONS="${_TG_PG_APPLIED_MIGRATIONS:+${_TG_PG_APPLIED_MIGRATIONS},}${version}"
    done

    printf 'Migrations complete (%d applied).\n' "$count"
}

tg_db_status() {
    tg_db_resolve_backend || return $?
    local backend="$_TG_RESOLVED_BACKEND"
    local pending
    pending="$(_tg_db_sqlite_pending_count)"

    printf 'Active backend : %s\n' "$backend"
    printf 'Configured     : %s\n' "${TG_DB_BACKEND:-auto}"
    printf 'SQLite path    : %s (pending sync: %s)\n' "$(tg_sqlite_path)" "$pending"
    if [[ "$backend" == "postgres" ]]; then
        printf 'PostgreSQL     : %s@%s:%s/%s\n' "${TG_DB_USER}" "${TG_DB_HOST}" "${TG_DB_PORT}" "${TG_DB_NAME}"
    fi
    printf '\n'

    if [[ "$backend" == "sqlite" ]]; then
        tg_db_sqlite_query "
            SELECT 'categories' AS table_name, COUNT(*) AS rows FROM categories
            UNION ALL SELECT 'tasks', COUNT(*) FROM tasks
            UNION ALL SELECT 'focus_sessions', COUNT(*) FROM focus_sessions
            UNION ALL SELECT 'reminders', COUNT(*) FROM reminders
            UNION ALL SELECT 'alert_events', COUNT(*) FROM alert_events
            UNION ALL SELECT 'diary_entries', COUNT(*) FROM diary_entries
            UNION ALL SELECT 'system_samples', COUNT(*) FROM system_samples;
        " -header -column
        return 0
    fi

    tg_db_psql -c "
        SELECT 'categories' AS table_name, COUNT(*) AS rows FROM categories
        UNION ALL SELECT 'tasks', COUNT(*) FROM tasks
        UNION ALL SELECT 'focus_sessions', COUNT(*) FROM focus_sessions
        UNION ALL SELECT 'reminders', COUNT(*) FROM reminders
        UNION ALL SELECT 'alert_events', COUNT(*) FROM alert_events
        UNION ALL SELECT 'diary_entries', COUNT(*) FROM diary_entries
        UNION ALL SELECT 'system_samples', COUNT(*) FROM system_samples;
    " || return $?
    tg_db_psql -c "SELECT version, applied_at FROM schema_migrations ORDER BY version ASC;"
}

tg_db_cmd() {
    local subcmd="${1:-status}"
    shift || true

    case "$subcmd" in
        check)
            tg_db_check || return $?
            tg_db_resolve_backend || return $?
            if [[ "$_TG_RESOLVED_BACKEND" == "sqlite" ]]; then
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
  sync       Push offline SQLite changes (new, edited, deleted) into PostgreSQL
  status     Show active backend, row counts, sync state, and migrations
EOF
            ;;
        *)
            tg_log_error "Unknown db subcommand: $subcmd"
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
