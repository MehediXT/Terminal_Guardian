#!/usr/bin/env bash
# Database backups are directories containing independently restorable snapshots.

_tg_backup_sqlite_command() {
    local path="$1"
    [[ "$path" != *$'\n'* && "$path" != *$'\r'* ]] || return 1
    path="${path//\\/\\\\}"
    path="${path//\"/\\\"}"
    printf '"%s"' "$path"
}

tg_backup_cmd() {
    if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
        printf '%s\n' 'Usage: tg backup <new-directory> [--sqlite-only]' \
            'Back up PostgreSQL and local offline SQLite data. --sqlite-only excludes PostgreSQL.'
        return 0
    fi
    local dest="${1:-}" sqlite_only=false db quoted mode
    [[ -n "$dest" && "$dest" != -* ]] || { tg_log_error 'Specify a new backup directory.'; return "$TG_EXIT_USAGE"; }
    shift
    if [[ "${1:-}" == --sqlite-only ]]; then sqlite_only=true; shift; fi
    [[ $# -eq 0 ]] || { tg_log_error 'Unknown backup option.'; return "$TG_EXIT_USAGE"; }
    _tg_db_refresh_env
    mode="${TG_DB_BACKEND:-auto}"
    db="$(tg_sqlite_path)"
    local include_pg=false
    if [[ "$sqlite_only" != true && "${mode,,}" != sqlite ]]; then
        if ! tg_db_pg_probe; then
            tg_log_error 'PostgreSQL is unavailable. Use --sqlite-only to explicitly exclude it.'
            return "$TG_EXIT_DB"
        fi
        tg_require_cmd pg_dump || return $?
        include_pg=true
    fi
    [[ -f "$db" || "$include_pg" == true ]] || { tg_log_error 'No database exists to back up.'; return "$TG_EXIT_DB"; }
    if [[ -f "$db" ]]; then tg_require_cmd sqlite3 || return $?; fi
    (umask 077; mkdir -- "$dest") || { tg_log_error 'Backup directory already exists or cannot be created.'; return "$TG_EXIT_ERROR"; }
    if [[ -f "$db" ]]; then
        quoted="$(_tg_backup_sqlite_command "$dest/sqlite.db")" || return "$TG_EXIT_ERROR"
        if ! sqlite3 -bail -cmd '.timeout 5000' "$db" ".backup $quoted"; then
            tg_log_error "SQLite backup failed; incomplete backup at $dest."
            return "$TG_EXIT_DB"
        fi
    fi
    if [[ "$include_pg" == true ]]; then
        local -a conn_args=()
        _tg_db_pg_conn_args conn_args
        if ! (umask 077; PGPASSWORD="${TG_DB_PASSWORD:-${PGPASSWORD:-}}" pg_dump --format=custom --no-owner --no-privileges -f "$dest/postgres.dump" "${conn_args[@]}"); then
            tg_log_error "PostgreSQL backup failed; incomplete backup at $dest."
            return "$TG_EXIT_DB"
        fi
    fi
    {
        printf 'terminal-guardian-backup-v1\n'
        [[ -f "$dest/sqlite.db" ]] && printf 'sqlite\n'
        [[ "$include_pg" == true ]] && printf 'postgres\n'
        true
    } > "$dest/manifest"
    printf 'Backup created: %s\n' "$dest"
}

tg_restore_cmd() {
    if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
        printf '%s\n' 'Usage: tg restore <backup-directory> --yes' \
            'Stop Terminal Guardian before restoring. This replaces the backed-up databases.'
        return 0
    fi
    local src="${1:-}" db quoted result
    [[ -n "$src" && $# -eq 2 && "$2" == --yes ]] || { tg_log_error 'Restore replaces data. Use: tg restore <backup-directory> --yes'; return "$TG_EXIT_USAGE"; }
    [[ -f "$src/manifest" && "$(head -n 1 "$src/manifest")" == terminal-guardian-backup-v1 ]] || { tg_log_error 'Not a valid Terminal Guardian backup.'; return "$TG_EXIT_ERROR"; }
    local has_sqlite=false has_pg=false item
    while IFS= read -r item; do
        case "$item" in sqlite) has_sqlite=true ;; postgres) has_pg=true ;; *) tg_log_error 'Invalid backup manifest.'; return "$TG_EXIT_ERROR" ;; esac
    done < <(tail -n +2 "$src/manifest")
    [[ "$has_sqlite" == true || "$has_pg" == true ]] || { tg_log_error 'Backup contains no databases.'; return "$TG_EXIT_ERROR"; }
    [[ "$has_sqlite" != true || -f "$src/sqlite.db" ]] && [[ "$has_pg" != true || -f "$src/postgres.dump" ]] || { tg_log_error 'Backup is incomplete.'; return "$TG_EXIT_ERROR"; }
    _tg_db_refresh_env
    if [[ "$has_sqlite" == true ]]; then
        tg_require_cmd sqlite3 || return $?
        result="$(sqlite3 -readonly "$src/sqlite.db" 'PRAGMA integrity_check;')" || return "$TG_EXIT_DB"
        [[ "$result" == ok ]] || { tg_log_error 'SQLite backup failed integrity check.'; return "$TG_EXIT_DB"; }
        result="$(sqlite3 -readonly "$src/sqlite.db" "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('tasks','diary_entries');")" || return "$TG_EXIT_DB"
        [[ "$result" == 2 ]] || { tg_log_error 'SQLite backup is missing application tables.'; return "$TG_EXIT_DB"; }
        db="$(tg_sqlite_path)"
        [[ ! "$src/sqlite.db" -ef "$db" ]] || { tg_log_error 'Backup and destination are the same file.'; return "$TG_EXIT_ERROR"; }
        mkdir -p -- "$(dirname "$db")" || return "$TG_EXIT_ERROR"
        quoted="$(_tg_backup_sqlite_command "$src/sqlite.db")" || return "$TG_EXIT_ERROR"
    fi
    if [[ "$has_pg" == true ]]; then
        tg_require_cmd pg_restore || return $?
        pg_restore --list "$src/postgres.dump" >/dev/null || { tg_log_error 'Invalid PostgreSQL backup.'; return "$TG_EXIT_DB"; }
        local -a conn_args=()
        _tg_db_pg_conn_args conn_args
        if [[ -n "${TG_DATABASE_URL:-}" ]]; then conn_args=(-d "$TG_DATABASE_URL"); fi
        if ! PGPASSWORD="${TG_DB_PASSWORD:-${PGPASSWORD:-}}" pg_restore --clean --if-exists --no-owner --no-privileges --single-transaction "${conn_args[@]}" "$src/postgres.dump"; then
            tg_log_error 'PostgreSQL restore failed; its transaction was rolled back.'
            return "$TG_EXIT_DB"
        fi
    fi
    if [[ "$has_sqlite" == true ]]; then
        if ! (umask 077; sqlite3 -bail -cmd '.timeout 5000' "$db" ".restore $quoted"); then
            tg_log_error 'SQLite restore failed. PostgreSQL may already have been restored.'
            return "$TG_EXIT_DB"
        fi
    fi
    printf 'Restore complete: %s\n' "$src"
}
