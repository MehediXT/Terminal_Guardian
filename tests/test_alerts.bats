#!/usr/bin/env bats

load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

@test "tg alerts --help prints alerts subcommands" {
    run "$TG_BIN" alerts --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"list"* ]]
    [[ "$output" == *"check"* ]]
    [[ "$output" == *"ack"* ]]
}

@test "tg alerts list shows configured thresholds" {
    run "$TG_BIN" alerts list
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU threshold:"* ]]
}

@test "alerts check raises a threshold alert once, then respects the cooldown" {
    run env TG_DISK_THRESHOLD=0 "$TG_BIN" alerts check
    [ "$status" -eq 0 ]
    [[ "$output" == *"Disk usage"* ]]
    [[ "$output" == *"1 alert(s) raised"* ]]

    run env TG_DISK_THRESHOLD=0 "$TG_BIN" alerts check
    [ "$status" -eq 0 ]
    [[ "$output" == *"0 alert(s) raised, 1 suppressed"* ]]

    [ "$(tg_test_sql 'SELECT COUNT(*) FROM system_samples;')" -eq 2 ]
}

@test "alerts check flags overdue tasks and history/ack work" {
    "$TG_BIN" task add "Late homework" --deadline 2020-01-01 >/dev/null
    run "$TG_BIN" alerts check
    [ "$status" -eq 0 ]
    [[ "$output" == *"overdue"* ]]

    run "$TG_BIN" alerts history
    [ "$status" -eq 0 ]
    [[ "$output" == *"Late homework"* ]]

    run "$TG_BIN" alerts ack all
    [ "$status" -eq 0 ]
    [[ "$output" == *"Acknowledged 1 alert(s)"* ]]

    run "$TG_BIN" alerts history --unack
    [[ "$output" == *"No alert events"* ]]
}

@test "alerts check rejects invalid thresholds" {
    run env TG_CPU_THRESHOLD=150 "$TG_BIN" alerts check
    [ "$status" -eq 3 ]
}

@test "reminders: add, list, deliver when due, delete" {
    run "$TG_BIN" reminder add --at "2020-01-01 09:00" "Past reminder"
    [ "$status" -eq 0 ]
    run "$TG_BIN" reminder add --at "+2h" "Future reminder"
    [ "$status" -eq 0 ]

    run "$TG_BIN" reminder list
    [[ "$output" == *"due"* ]]
    [[ "$output" == *"pending"* ]]

    run "$TG_BIN" reminder check
    [ "$status" -eq 0 ]
    [[ "$output" == *"Past reminder"* ]]
    [[ "$output" != *"Future reminder"* ]]

    run "$TG_BIN" reminder delete 2
    [ "$status" -eq 0 ]
    run "$TG_BIN" reminder delete 2
    [ "$status" -eq 1 ]

    run "$TG_BIN" reminder add "no time given"
    [ "$status" -eq 2 ]
}
