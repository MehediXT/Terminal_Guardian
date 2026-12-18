#!/usr/bin/env bats
# Runs against a throwaway PostgreSQL server started for this file, listening
# only on a Unix socket in a temp directory. Skipped when PostgreSQL's server
# programs (initdb, pg_ctl) are not installed.

load test_helper

_pg_bin() {
    local dir
    if command -v initdb >/dev/null 2>&1 && command -v pg_ctl >/dev/null 2>&1; then
        dirname "$(command -v initdb)"
        return 0
    fi
    for dir in /usr/lib/postgresql/*/bin; do
        [[ -x "$dir/initdb" && -x "$dir/pg_ctl" ]] && { printf '%s' "$dir"; return 0; }
    done
    return 1
}

setup_file() {
    PG_BIN="$(_pg_bin)" || { export TG_PG_SKIP=1; return 0; }
    PG_TMP="$(mktemp -d)"
    export PG_TMP PG_BIN
    "$PG_BIN/initdb" -D "$PG_TMP/data" -U tgtest --auth=trust >/dev/null 2>&1 || { export TG_PG_SKIP=1; return 0; }
    "$PG_BIN/pg_ctl" -D "$PG_TMP/data" -w -l "$PG_TMP/pg.log" \
        -o "-p 55439 -k $PG_TMP -c listen_addresses=''" start >/dev/null 2>&1 || { export TG_PG_SKIP=1; return 0; }
}

teardown_file() {
    if [[ -n "${PG_TMP:-}" && -d "$PG_TMP/data" ]]; then
        "$PG_BIN/pg_ctl" -D "$PG_TMP/data" -m immediate stop >/dev/null 2>&1 || true
        rm -rf "$PG_TMP"
    fi
}

setup() {
    [[ -z "${TG_PG_SKIP:-}" ]] || skip "PostgreSQL server programs (initdb, pg_ctl) are not installed"
    tg_test_setup
    # Every test gets its own empty database.
    TG_DB_NAME="tg_$(date +%s%N)"
    psql -h "$PG_TMP" -p 55439 -U tgtest -d postgres -qc "CREATE DATABASE $TG_DB_NAME;" >/dev/null
    export TG_DB_NAME TG_DB_BACKEND=postgres TG_DB_HOST="$PG_TMP" TG_DB_PORT=55439 TG_DB_USER=tgtest
    unset TG_DB_PASSWORD TG_DATABASE_URL
}
teardown() { tg_test_teardown; }

@test "a brand-new PostgreSQL database is reachable and gets migrated" {
    run "$TG_BIN" db check
    [ "$status" -eq 0 ]
    [[ "$output" == *"PostgreSQL connection OK"* ]]
    run "$TG_BIN" db migrate
    [ "$status" -eq 0 ]
    run "$TG_BIN" db status
    [ "$status" -eq 0 ]
    [[ "$output" == *"Active backend : postgres"* ]]
    [[ "$output" == *"diary_entries"* ]]
    [[ "$output" == *"004_add_diary_entries.sql"* ]]
}

@test "auto mode uses a fresh PostgreSQL database instead of falling back to SQLite" {
    run env TG_DB_BACKEND=auto "$TG_BIN" db status
    [ "$status" -eq 0 ]
    [[ "$output" == *"Active backend : postgres"* ]]
}

@test "tasks, diary and reports work on PostgreSQL" {
    run "$TG_BIN" task add "PG task" -p high --deadline today
    [ "$status" -eq 0 ]
    run "$TG_BIN" diary add "it's a 'quoted' day" --mood 8
    [ "$status" -eq 0 ]
    run "$TG_BIN" diary add "second line"
    run "$TG_BIN" diary show
    [[ "$output" == *$'it\'s a \'quoted\' day\nsecond line'* ]]
    run "$TG_BIN" diary search QUOTED
    [[ "$output" == *"$(date +%F)"* ]]
    run "$TG_BIN" report daily
    [ "$status" -eq 0 ]
    [[ "$output" == *"8/10 (good)"* ]]
    run "$TG_BIN" report weekly
    [ "$status" -eq 0 ]
    [[ "$output" == *"Average mood   : 8.0 / 10"* ]]
}

@test "backup restores PostgreSQL and pending offline SQLite data" {
    "$TG_BIN" task add 'Postgres before backup' >/dev/null
    "$TG_BIN" diary add 'Postgres diary before backup' --mood 8 >/dev/null
    env TG_DB_BACKEND=sqlite "$TG_BIN" task add 'Offline before backup' >/dev/null
    run "$TG_BIN" backup "$TG_TEST_TMP/backup"
    [ "$status" -eq 0 ]
    "$TG_BIN" task add 'Postgres after backup' >/dev/null
    env TG_DB_BACKEND=sqlite "$TG_BIN" task add 'Offline after backup' >/dev/null
    run "$TG_BIN" restore "$TG_TEST_TMP/backup" --yes
    [ "$status" -eq 0 ]
    run env TG_DB_BACKEND=sqlite "$TG_BIN" task list
    [[ "$output" == *'Offline before backup'* ]]
    [[ "$output" != *'Offline after backup'* ]]
    # Query directly so auto-sync does not alter the restored state.
    run psql -h "$TG_DB_HOST" -p "$TG_DB_PORT" -U "$TG_DB_USER" -d "$TG_DB_NAME" -Atc 'SELECT title FROM tasks ORDER BY id'
    [[ "$output" == *'Postgres before backup'* ]]
    [[ "$output" != *'Postgres after backup'* ]]
    run psql -h "$TG_DB_HOST" -p "$TG_DB_PORT" -U "$TG_DB_USER" -d "$TG_DB_NAME" -Atc 'SELECT body FROM diary_entries'
    [[ "$output" == *'Postgres diary before backup'* ]]
}

@test "invalid PostgreSQL backup is rejected without changing either database" {
    "$TG_BIN" task add 'Live PostgreSQL task' >/dev/null
    env TG_DB_BACKEND=sqlite "$TG_BIN" task add 'Live SQLite task' >/dev/null
    "$TG_BIN" backup "$TG_TEST_TMP/backup" >/dev/null
    printf 'not a PostgreSQL archive' > "$TG_TEST_TMP/backup/postgres.dump"
    run "$TG_BIN" restore "$TG_TEST_TMP/backup" --yes
    [ "$status" -ne 0 ]
    run psql -h "$TG_DB_HOST" -p "$TG_DB_PORT" -U "$TG_DB_USER" -d "$TG_DB_NAME" -Atc 'SELECT title FROM tasks'
    [[ "$output" == *'Live PostgreSQL task'* ]]
    run env TG_DB_BACKEND=sqlite "$TG_BIN" task list
    [[ "$output" == *'Live SQLite task'* ]]
}

@test "diary entries written offline in SQLite sync to PostgreSQL, deletes too" {
    run env TG_DB_BACKEND=sqlite "$TG_BIN" diary add "offline day" --date 2026-01-10 --mood 3
    [ "$status" -eq 0 ]
    run "$TG_BIN" db sync
    [ "$status" -eq 0 ]
    [[ "$output" == *"1 diary entries"* ]]
    run "$TG_BIN" diary show 2026-01-10
    [[ "$output" == *"offline day"* ]]
    run env TG_DB_BACKEND=sqlite "$TG_BIN" diary delete 2026-01-10 --yes
    run "$TG_BIN" db sync
    [[ "$output" == *"1 deletions"* ]]
    run "$TG_BIN" diary show 2026-01-10
    [[ "$output" == *"No diary entry"* ]]
}
