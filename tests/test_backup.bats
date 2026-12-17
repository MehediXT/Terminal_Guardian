#!/usr/bin/env bats
load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

@test "SQLite backup and restore recover tasks and diary entries" {
    "$TG_BIN" task add 'Before backup' >/dev/null
    "$TG_BIN" diary add 'My entry' --mood 8 >/dev/null
    run "$TG_BIN" backup "$TG_TEST_TMP/backup with spaces"
    [ "$status" -eq 0 ]
    "$TG_BIN" task add 'After backup' >/dev/null
    run "$TG_BIN" restore "$TG_TEST_TMP/backup with spaces" --yes
    [ "$status" -eq 0 ]
    run "$TG_BIN" task list
    [[ "$output" == *'Before backup'* ]]
    [[ "$output" != *'After backup'* ]]
    run "$TG_BIN" diary show
    [[ "$output" == *'My entry'* ]]
}

@test "restore requires confirmation and rejects incomplete backups without changing data" {
    "$TG_BIN" task add 'Keep me' >/dev/null
    "$TG_BIN" backup "$TG_TEST_TMP/backup" >/dev/null
    run "$TG_BIN" restore "$TG_TEST_TMP/backup"
    [ "$status" -ne 0 ]
    rm "$TG_TEST_TMP/backup/sqlite.db"
    run "$TG_BIN" restore "$TG_TEST_TMP/backup" --yes
    [ "$status" -ne 0 ]
    run "$TG_BIN" task list
    [[ "$output" == *'Keep me'* ]]
}

@test "backup refuses existing directories and does not silently omit unavailable PostgreSQL" {
    "$TG_BIN" task add 'Keep me' >/dev/null
    run "$TG_BIN" backup "$TG_TEST_TMP"
    [ "$status" -ne 0 ]
    run env TG_DB_BACKEND=auto TG_DB_HOST=127.0.0.1 TG_DB_PORT=59999 "$TG_BIN" backup "$TG_TEST_TMP/auto"
    [ "$status" -ne 0 ]
    run env TG_DB_BACKEND=auto TG_DB_HOST=127.0.0.1 TG_DB_PORT=59999 "$TG_BIN" backup "$TG_TEST_TMP/auto" --sqlite-only
    [ "$status" -eq 0 ]
}

@test "restore rejects a corrupt SQLite snapshot without changing the live database" {
    "$TG_BIN" task add 'Keep me' >/dev/null
    "$TG_BIN" backup "$TG_TEST_TMP/backup" >/dev/null
    printf 'not a sqlite database' > "$TG_TEST_TMP/backup/sqlite.db"
    run "$TG_BIN" restore "$TG_TEST_TMP/backup" --yes
    [ "$status" -ne 0 ]
    run "$TG_BIN" task list
    [[ "$output" == *'Keep me'* ]]
}
