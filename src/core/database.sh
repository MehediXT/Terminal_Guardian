#!/usr/bin/env bash
# PostgreSQL connection and migration management for Terminal Guardian.

if [[ -n "${_TG_CORE_DATABASE_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_DATABASE_LOADED=1

tg_db_psql() {
    tg_require_cmd psql || return $?

    local -a conn_args=()
    if [[ -n "${TG_DATABASE_URL:-}" ]]; then
        conn_args+=("$TG_DATABASE_URL")
    else
        conn_args+=(
            -h "$TG_DB_HOST"
            -p "$TG_DB_PORT"
            -U "$TG_DB_USER"
            -d "$TG_DB_NAME"
        )
    fi

    if ! psql "${conn_args[@]}" -v ON_ERROR_STOP=1 -X -q "$@"; then
        tg_log_error "Database command failed."
        return "$TG_EXIT_DB"
    fi
}

tg_db_check() {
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
    local migrations_dir="${1:-$TG_ROOT_DIR/database/migrations}"

    if [[ ! -d "$migrations_dir" ]]; then
        tg_log_error "Migrations directory not found: $migrations_dir"
        return "$TG_EXIT_ERROR"
    fi

    tg_db_check || return $?
    tg_db_ensure_migrations_table || return $?

    local file version already_applied
    local count=0
    for file in "$migrations_dir"/*.sql; do
        [[ -e "$file" ]] || continue
        version="$(basename "$file")"
        already_applied="$(
            tg_db_psql -t -A \
                -v migration_version="$version" \
                -c "SELECT 1 FROM schema_migrations WHERE version = :'migration_version' LIMIT 1;"
        )"
        if [[ "$already_applied" == "1" ]]; then
            tg_log_debug "Migration already applied: $version"
            continue
        fi

        tg_log_info "Applying migration: $version"
        tg_db_psql -1 -v migration_version="$version" -f "$file" \
            -c "INSERT INTO schema_migrations (version) VALUES (:'migration_version');"
        count=$((count + 1))
    done

    printf 'Migrations complete (%d applied).\n' "$count"
}

tg_db_status() {
    tg_db_check || return $?
    tg_db_ensure_migrations_table || return $?
    tg_db_psql -c "SELECT version, applied_at FROM schema_migrations ORDER BY version ASC;"
}

tg_db_cmd() {
    local subcmd="${1:-status}"
    shift || true

    case "$subcmd" in
        check)
            tg_db_check && echo "PostgreSQL connection OK."
            ;;
        migrate)
            tg_db_migrate "$@"
            ;;
        status)
            tg_db_status
            ;;
        -h|--help|help)
            cat <<'EOF'
Usage: tg db <subcommand>

Subcommands:
  check      Verify connection to PostgreSQL
  migrate    Apply pending SQL migrations in database/migrations/
  status     Show applied migrations
EOF
            ;;
        *)
            tg_log_error "Unknown db subcommand: $subcmd"
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
