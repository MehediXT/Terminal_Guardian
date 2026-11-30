#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    TG_BIN="$PROJECT_ROOT/bin/tg"
    MOCK_BIN_DIR="$(mktemp -d)"
    MOCK_PSQL_LOG="$MOCK_BIN_DIR/psql.log"
}

teardown() {
    rm -rf "$MOCK_BIN_DIR"
}

_setup_mock_psql() {
    local canned_output="${1:-}"
    cat > "$MOCK_BIN_DIR/psql" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$MOCK_PSQL_LOG"
if [[ " \$* " == *" -f - "* ]]; then
    cat >> "$MOCK_PSQL_LOG"
fi
printf '%s' "$canned_output"
EOF
    chmod +x "$MOCK_BIN_DIR/psql"
    export PATH="$MOCK_BIN_DIR:$PATH"
}

@test "tg task --help prints task subcommands" {
    run "$TG_BIN" task --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"add"* ]]
    [[ "$output" == *"reopen"* ]]
    [[ "$output" == *"overdue"* ]]
}

@test "tg category --help prints category subcommands" {
    run "$TG_BIN" category --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"list"* ]]
    [[ "$output" == *"add"* ]]
    [[ "$output" == *"delete"* ]]
}

@test "tg task rejects unknown subcommand" {
    run "$TG_BIN" task unknown
    [ "$status" -eq 2 ]
}

@test "tg category rejects unknown subcommand" {
    run "$TG_BIN" category unknown
    [ "$status" -eq 2 ]
}

@test "tg task add validates non-empty title, priority, deadline, and estimate" {
    run "$TG_BIN" task add "" </dev/null
    [ "$status" -eq 3 ]

    run "$TG_BIN" task add "Read OS notes" --priority urgent
    [ "$status" -eq 3 ]

    run "$TG_BIN" task add "Read OS notes" --deadline not-a-date
    [ "$status" -eq 3 ]

    run "$TG_BIN" task add "Read OS notes" --estimate 0
    [ "$status" -eq 3 ]
}

@test "tg task show/complete/reopen/delete/update require valid positive task ID" {
    run "$TG_BIN" task show abc
    [ "$status" -eq 3 ]

    run "$TG_BIN" task complete 0
    [ "$status" -eq 3 ]

    run "$TG_BIN" task reopen -5
    [ "$status" -eq 3 ]

    run "$TG_BIN" task delete abc
    [ "$status" -eq 3 ]

    run "$TG_BIN" task update 12
    [ "$status" -eq 2 ]
}

@test "tg task add creates task with parameterized psql call" {
    _setup_mock_psql "42"
    run "$TG_BIN" task add "Finish OS lab" --priority high --estimate 60 --deadline "2026-12-01"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Created task #42: Finish OS lab"* ]]
    grep -q "title=Finish OS lab" "$MOCK_PSQL_LOG"
    grep -q "priority=high" "$MOCK_PSQL_LOG"
    grep -q "estimate=60" "$MOCK_PSQL_LOG"
}

@test "tg task complete and reopen invoke parameterized UPDATE" {
    _setup_mock_psql "Finish OS lab"
    run "$TG_BIN" task complete 42
    [ "$status" -eq 0 ]
    [[ "$output" == *"Completed task #42: Finish OS lab"* ]]
    grep -q "target_status=completed" "$MOCK_PSQL_LOG"

    run "$TG_BIN" task reopen 42
    [ "$status" -eq 0 ]
    [[ "$output" == *"Reopened task #42: Finish OS lab"* ]]
    grep -q "target_status=pending" "$MOCK_PSQL_LOG"
}

@test "tg task delete --yes removes task without prompt" {
    _setup_mock_psql "Finish OS lab"
    run "$TG_BIN" task delete 42 --yes
    [ "$status" -eq 0 ]
    [[ "$output" == *"Deleted task #42: Finish OS lab"* ]]
    grep -q "DELETE FROM tasks" "$MOCK_PSQL_LOG"
}

@test "tg category add invokes parameterized category lookup/insert" {
    _setup_mock_psql "7"
    run "$TG_BIN" category add "Study"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Category ready: [7] Study"* ]]
    grep -q "cat_name=Study" "$MOCK_PSQL_LOG"
}

@test "tg auto-creates SQLite fallback and runs full task CRUD when PostgreSQL is unavailable" {
    local tmp_sqlite="$MOCK_BIN_DIR/fallback.db"
    run env TG_DB_BACKEND=auto TG_DB_HOST=127.0.0.1 TG_DB_PORT=59999 TG_SQLITE_PATH="$tmp_sqlite" \
        "$TG_BIN" task add "Offline sqlite task" --priority high --category "OfflineCat" --deadline "2026-12-01" --estimate 30
    [ "$status" -eq 0 ]
    [ -f "$tmp_sqlite" ]
    [[ "$output" == *"Created task #1: Offline sqlite task"* ]]

    run env TG_DB_BACKEND=sqlite TG_SQLITE_PATH="$tmp_sqlite" "$TG_BIN" task list
    [ "$status" -eq 0 ]
    [[ "$output" == *"Offline sqlite task"* ]]
    [[ "$output" == *"OfflineCat"* ]]

    run env TG_DB_BACKEND=sqlite TG_SQLITE_PATH="$tmp_sqlite" "$TG_BIN" task complete 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"Completed task #1: Offline sqlite task"* ]]
}
