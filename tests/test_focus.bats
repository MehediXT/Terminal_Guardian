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

@test "focus start accepts any length, h/m formats and presets" {
    run "$TG_BIN" focus start --minutes 37
    [ "$status" -eq 0 ]
    [[ "$output" == *"37 min"* ]]
    run "$TG_BIN" focus stop --cancel
    run "$TG_BIN" focus start --minutes 1h30
    [ "$status" -eq 0 ]
    [[ "$output" == *"90 min"* ]]
    run "$TG_BIN" focus stop --cancel
    run "$TG_BIN" focus start --preset pomodoro
    [ "$status" -eq 0 ]
    [[ "$output" == *"25 min"* ]]
    run "$TG_BIN" focus stop --cancel
}

@test "focus start rejects lengths outside 1-600 and unknown presets" {
    run "$TG_BIN" focus start --minutes 601
    [ "$status" -ne 0 ]
    run "$TG_BIN" focus start --minutes 0
    [ "$status" -ne 0 ]
    run "$TG_BIN" focus start --preset nope
    [ "$status" -ne 0 ]
}

@test "focus presets lists defaults and custom TG_FOCUS_PRESETS" {
    run "$TG_BIN" focus presets
    [ "$status" -eq 0 ]
    [[ "$output" == *"pomodoro"* ]]
    [[ "$output" == *"25 min"* ]]
    run env TG_FOCUS_PRESETS="exam:120 45" "$TG_BIN" focus presets
    [ "$status" -eq 0 ]
    [[ "$output" == *"exam"* ]]
    [[ "$output" == *"120 min"* ]]
    [[ "$output" == *"45m"* ]]
}

@test "a completed session starts a break that ends on time" {
    run "$TG_BIN" focus start --minutes 1
    [ "$status" -eq 0 ]
    local state="$TG_STATE_DIR/focus_session"
    sed -i "s/^seg_start=.*/seg_start=$(( $(date +%s) - 120 ))/" "$state"
    run "$TG_BIN" focus status
    [ "$status" -eq 0 ]
    [[ "$output" == *"completed"* ]]
    [[ "$output" == *"break"* ]]
    [ -f "$TG_STATE_DIR/focus_break" ]
    run "$TG_BIN" focus status
    [[ "$output" == *"On a short break"* ]]
    sed -i "s/^start=.*/start=$(( $(date +%s) - 3600 ))/" "$TG_STATE_DIR/focus_break"
    run "$TG_BIN" focus status
    [[ "$output" == *"Break is over"* ]]
    [ ! -f "$TG_STATE_DIR/focus_break" ]
}

@test "focus break and skip manage a manual break" {
    run "$TG_BIN" focus break --minutes 5
    [ "$status" -eq 0 ]
    [[ "$output" == *"5-minute short break"* ]]
    run "$TG_BIN" focus break --long
    [[ "$output" == *"long break"* ]]
    run "$TG_BIN" focus skip
    [[ "$output" == *"Break ended"* ]]
    run "$TG_BIN" focus skip
    [[ "$output" == *"No break is running"* ]]
}

@test "auto break can be turned off" {
    run "$TG_BIN" focus start --minutes 1
    sed -i "s/^seg_start=.*/seg_start=$(( $(date +%s) - 120 ))/" "$TG_STATE_DIR/focus_session"
    run env TG_AUTO_BREAK=false "$TG_BIN" focus status
    [[ "$output" == *"completed"* ]]
    [ ! -f "$TG_STATE_DIR/focus_break" ]
}
