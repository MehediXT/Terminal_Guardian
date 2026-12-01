#!/usr/bin/env bats

load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

@test "tg system --help prints system monitoring subcommands" {
    run "$TG_BIN" system --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"cpu"* ]]
    [[ "$output" == *"memory"* ]]
    [[ "$output" == *"network"* ]]
}

@test "tg system rejects unknown subcommand" {
    run "$TG_BIN" system unknown
    [ "$status" -eq 2 ]
}

@test "tg system status shows CPU, memory and disk" {
    run "$TG_BIN" system status -i 0.1
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU"* ]]
    [[ "$output" == *"Memory"* ]]
    [[ "$output" == *"Disk"* ]]
}

@test "tg system status --json emits valid JSON" {
    command -v jq >/dev/null || skip "jq not installed"
    run "$TG_BIN" system status --json -i 0.1
    [ "$status" -eq 0 ]
    echo "$output" | jq -e '.cpu_percent >= 0 and .memory_percent >= 0 and (.load | length) == 3'
}

@test "tg system disk/memory/cpu --json are valid JSON" {
    command -v jq >/dev/null || skip "jq not installed"
    run "$TG_BIN" system disk --json
    [ "$status" -eq 0 ]
    echo "$output" | jq -e '.filesystems | length >= 1'
    run "$TG_BIN" system memory --json
    echo "$output" | jq -e '.total_kb > 0'
    run "$TG_BIN" system cpu --json -i 0.1
    echo "$output" | jq -e '.cores >= 1'
}

@test "tg system processes validates options" {
    run "$TG_BIN" system processes --limit 3 --sort mem
    [ "$status" -eq 0 ]
    [[ "$output" == *"PID"* ]]
    run "$TG_BIN" system processes --sort disk
    [ "$status" -eq 2 ]
}
