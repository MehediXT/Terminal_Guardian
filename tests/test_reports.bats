#!/usr/bin/env bats

load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

@test "daily report summarises tasks and focus" {
    "$TG_BIN" task add "Done today" -c Study >/dev/null
    "$TG_BIN" task complete 1 >/dev/null
    tg_test_sql "INSERT INTO focus_sessions (planned_minutes, actual_seconds, status, ended_at) VALUES (25, 1500, 'completed', strftime('%Y-%m-%dT%H:%M:%SZ','now'));"

    run "$TG_BIN" report daily
    [ "$status" -eq 0 ]
    [[ "$output" == *"Completed        : 1"* ]]
    [[ "$output" == *"Done today"* ]]
    [[ "$output" == *"25m 0s"* ]]
}

@test "weekly report lists seven days and category totals" {
    "$TG_BIN" task add "Weekly item" -c Study >/dev/null
    "$TG_BIN" task complete 1 >/dev/null

    run "$TG_BIN" report weekly
    [ "$status" -eq 0 ]
    [ "$(grep -cE '^  [0-9]{4}-[0-9]{2}-[0-9]{2} ' <<< "$output")" -eq 7 ]
    [[ "$output" == *"Study"* ]]
}

@test "report validates --date" {
    run "$TG_BIN" report daily --date 2026-13-40
    [ "$status" -eq 3 ]
    run "$TG_BIN" report daily --date yesterday
    [ "$status" -eq 0 ]
}

@test "ai commands fail cleanly when Ollama is not reachable" {
    run env TG_OLLAMA_HOST=http://127.0.0.1:59998 "$TG_BIN" ai plan
    [ "$status" -ne 0 ]
    [[ "$output" == *"not reachable"* || "$output" == *"not found"* ]]

    run env TG_OLLAMA_HOST=http://example.com:11434 "$TG_BIN" ai plan
    [ "$status" -eq 3 ]
    [[ "$output" == *"not a local address"* ]]
}
