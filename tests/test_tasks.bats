#!/usr/bin/env bats

load test_helper

setup() {
    tg_test_setup
    MOCK_BIN_DIR="$TG_TEST_TMP/mockbin"
    MOCK_PSQL_LOG="$MOCK_BIN_DIR/psql.log"
    mkdir -p "$MOCK_BIN_DIR"
}

teardown() { tg_test_teardown; }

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
    export TG_DB_BACKEND=postgres
}

@test "tg task --help prints task subcommands" {
    run "$TG_BIN" task --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"add"* ]]
    [[ "$output" == *"reopen"* ]]
    [[ "$output" == *"overdue"* ]]
    [[ "$output" == *"start"* ]]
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
    grep -q "deadline=2026-12-01T23:59:59" "$MOCK_PSQL_LOG"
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

@test "auto mode falls back to SQLite and runs full task CRUD when PostgreSQL is unavailable" {
    run env TG_DB_BACKEND=auto TG_DB_HOST=127.0.0.1 TG_DB_PORT=59999 \
        "$TG_BIN" task add "Offline sqlite task" --priority high --category "OfflineCat" --deadline "2026-12-01" --estimate 30
    [ "$status" -eq 0 ]
    [ -f "$TG_SQLITE_PATH" ]
    [[ "$output" == *"Created task #1: Offline sqlite task"* ]]

    run "$TG_BIN" task list
    [ "$status" -eq 0 ]
    [[ "$output" == *"Offline sqlite task"* ]]
    [[ "$output" == *"OfflineCat"* ]]

    run "$TG_BIN" task start 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"Started task #1"* ]]

    run "$TG_BIN" task complete 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"Completed task #1: Offline sqlite task"* ]]
}

@test "a task due today is listed today but not overdue" {
    "$TG_BIN" task add "Due tonight" --deadline today >/dev/null
    "$TG_BIN" task add "Long overdue" --deadline 2020-01-01 >/dev/null

    run "$TG_BIN" task today
    [ "$status" -eq 0 ]
    [[ "$output" == *"Due tonight"* ]]

    run "$TG_BIN" task overdue
    [ "$status" -eq 0 ]
    [[ "$output" == *"Long overdue"* ]]
    [[ "$output" != *"Due tonight"* ]]
}

@test "editing or deleting a synced task queues it for the next sync" {
    "$TG_BIN" task add "Synced task" >/dev/null
    "$TG_BIN" task add "Doomed task" >/dev/null
    tg_test_sql "UPDATE tasks SET pg_id = 100 + id, synced_at = '2026-01-01T00:00:00Z';"

    "$TG_BIN" task update 1 --priority critical >/dev/null
    [ -z "$(tg_test_sql 'SELECT synced_at FROM tasks WHERE id = 1;')" ]

    "$TG_BIN" task delete 2 --yes >/dev/null
    [ "$(tg_test_sql "SELECT table_name || ':' || pg_id FROM sync_deletions;")" = "tasks:102" ]
}

@test "tg task show includes focused time" {
    "$TG_BIN" task add "Show me" >/dev/null
    run "$TG_BIN" task show 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"Focused:"* ]]
}

@test "tg task search matches every word in any order, ignoring case" {
    "$TG_BIN" task add "Finish OS lab report" >/dev/null
    "$TG_BIN" task add "Lab quiz" >/dev/null
    "$TG_BIN" task add "Buy groceries" -d "milk and eggs" >/dev/null

    run "$TG_BIN" task search REPORT lab
    [ "$status" -eq 0 ]
    [[ "$output" == *"Finish OS lab report"* ]]
    [[ "$output" != *"Lab quiz"* ]]

    run "$TG_BIN" task search milk
    [ "$status" -eq 0 ]
    [[ "$output" == *"Buy groceries"* ]]

    # Quoted words are one phrase, so the order matters there.
    run "$TG_BIN" task search "report lab"
    [ "$status" -eq 0 ]
    [[ "$output" == *"No matching tasks."* ]]
}

@test "tg task search includes completed tasks unless --active" {
    "$TG_BIN" task add "Old essay" >/dev/null
    "$TG_BIN" task complete 1 >/dev/null

    run "$TG_BIN" task search essay
    [ "$status" -eq 0 ]
    [[ "$output" == *"Old essay"* ]]
    [[ "$output" == *"completed"* ]]

    run "$TG_BIN" task search essay --active
    [ "$status" -eq 0 ]
    [[ "$output" == *"No matching tasks."* ]]
}

@test "task search and list --search treat % and _ literally" {
    "$TG_BIN" task add "Raise score by 50%" >/dev/null
    "$TG_BIN" task add "Raise score by 500" >/dev/null
    "$TG_BIN" task add "rename my_file" >/dev/null
    "$TG_BIN" task add "rename myxfile" >/dev/null

    run "$TG_BIN" task search "50%"
    [ "$status" -eq 0 ]
    [[ "$output" == *"by 50%"* ]]
    [[ "$output" != *"by 500"* ]]

    run "$TG_BIN" task list --search my_file
    [ "$status" -eq 0 ]
    [[ "$output" == *"my_file"* ]]
    [[ "$output" != *"myxfile"* ]]
}

@test "tg task search without words is a usage error" {
    run "$TG_BIN" task search
    [ "$status" -eq 2 ]
    [[ "$output" == *"Nothing to search for"* ]]
}

@test "tg category list reports empty state when no categories exist" {
    run "$TG_BIN" category list
    [ "$status" -eq 0 ]
    [[ "$output" == *"No categories found."* ]]
}
