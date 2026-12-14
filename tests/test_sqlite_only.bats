#!/usr/bin/env bats
# Without PostgreSQL, auto mode must run every database feature on SQLite.
# (Task CRUD in this mode is covered in test_tasks.bats.)

load test_helper

setup() {
    tg_test_setup
    # auto mode with nothing listening on the PostgreSQL port
    export TG_DB_BACKEND=auto TG_DB_HOST=127.0.0.1 TG_DB_PORT=59999
}
teardown() { tg_test_teardown; }

@test "sqlite-only: db check and db status report the SQLite fallback" {
    run "$TG_BIN" db check
    [ "$status" -eq 0 ]
    [[ "$output" == *"SQLite fallback OK"* ]]

    run "$TG_BIN" db status
    [ "$status" -eq 0 ]
    [[ "$output" == *"Active backend : sqlite"* ]]
}

@test "sqlite-only: focus sessions start, pause, resume, stop and show in history" {
    "$TG_BIN" task add "Essay" >/dev/null

    run "$TG_BIN" focus start --task 1 --minutes 25
    [ "$status" -eq 0 ]
    [[ "$output" == *"Started focus session #1: 25 min on \"Essay\""* ]]

    run "$TG_BIN" focus status
    [ "$status" -eq 0 ]
    [[ "$output" == *"RUNNING"* ]]

    run "$TG_BIN" focus pause
    [ "$status" -eq 0 ]
    run "$TG_BIN" focus resume
    [ "$status" -eq 0 ]
    run "$TG_BIN" focus stop
    [ "$status" -eq 0 ]

    run "$TG_BIN" focus history
    [ "$status" -eq 0 ]
    [[ "$output" == *"Essay"* ]]
    [[ "$output" == *"Shown: 1 session(s)"* ]]
}

@test "sqlite-only: reminders are scheduled and listed" {
    "$TG_BIN" task add "Essay" >/dev/null

    run "$TG_BIN" reminder add --at "+1h" --task 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"Reminder #1 scheduled"* ]]

    run "$TG_BIN" reminder list
    [ "$status" -eq 0 ]
    [[ "$output" == *"pending"* ]]
}

@test "sqlite-only: diary entries, mood and stats" {
    run "$TG_BIN" diary add "Good day" --mood 8
    [ "$status" -eq 0 ]

    run "$TG_BIN" diary show
    [ "$status" -eq 0 ]
    [[ "$output" == *"Good day"* ]]
    [[ "$output" == *"8/10"* ]]

    run "$TG_BIN" diary stats
    [ "$status" -eq 0 ]
    [[ "$output" == *"Average mood : 8.0"* ]]
}

@test "sqlite-only: calendar, reports and alerts run on the SQLite backend" {
    "$TG_BIN" task add "Essay" --deadline tomorrow >/dev/null

    run "$TG_BIN" calendar
    [ "$status" -eq 0 ]

    run "$TG_BIN" report daily
    [ "$status" -eq 0 ]
    [[ "$output" == *"(sqlite backend)"* ]]

    run "$TG_BIN" report weekly
    [ "$status" -eq 0 ]
    [[ "$output" == *"(sqlite backend)"* ]]

    run "$TG_BIN" alerts check --quiet
    [ "$status" -eq 0 ]

    run "$TG_BIN" alerts history
    [ "$status" -eq 0 ]
}
