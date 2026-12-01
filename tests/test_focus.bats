#!/usr/bin/env bats

load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

@test "tg focus --help prints focus subcommands" {
    run "$TG_BIN" focus --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"start"* ]]
    [[ "$output" == *"history"* ]]
}

@test "tg focus rejects unknown subcommand" {
    run "$TG_BIN" focus unknown
    [ "$status" -eq 2 ]
}

@test "focus session lifecycle: start, pause, resume, stop, history" {
    "$TG_BIN" task add "Study scheduling" >/dev/null

    run "$TG_BIN" focus start --task 1 --minutes 25
    [ "$status" -eq 0 ]
    [[ "$output" == *"Started focus session #1: 25 min"* ]]
    [ -f "$TG_STATE_DIR/focus_session" ]

    run "$TG_BIN" focus start --minutes 10
    [ "$status" -eq 1 ]

    run "$TG_BIN" focus pause
    [ "$status" -eq 0 ]
    run "$TG_BIN" focus status
    [[ "$output" == *"PAUSED"* ]]

    run "$TG_BIN" focus resume
    [ "$status" -eq 0 ]

    run "$TG_BIN" focus stop --note "test run"
    [ "$status" -eq 0 ]
    [[ "$output" == *"interrupted"* ]]
    [ ! -f "$TG_STATE_DIR/focus_session" ]

    run "$TG_BIN" focus history
    [ "$status" -eq 0 ]
    [[ "$output" == *"Study scheduling"* ]]
    [[ "$output" == *"interrupted"* ]]
}

@test "an elapsed focus session is auto-completed by status" {
    "$TG_BIN" focus start --minutes 1 >/dev/null
    local past=$(( $(date +%s) - 120 ))
    sed -i "s/^seg_start=.*/seg_start=${past}/" "$TG_STATE_DIR/focus_session"

    run "$TG_BIN" focus status
    [ "$status" -eq 0 ]
    [[ "$output" == *"completed"* ]]
    [ "$(tg_test_sql "SELECT status || ':' || actual_seconds FROM focus_sessions WHERE id = 1;")" = "completed:60" ]
}

@test "focus start validates task and minutes" {
    run "$TG_BIN" focus start --task 999
    [ "$status" -eq 1 ]
    run "$TG_BIN" focus start --minutes 0
    [ "$status" -eq 3 ]
    run "$TG_BIN" focus start --minutes 9999
    [ "$status" -eq 3 ]
}
