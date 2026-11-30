#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    TG_BIN="$PROJECT_ROOT/bin/tg"
}

@test "tg task --help prints task subcommands" {
    run "$TG_BIN" task --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"add"* ]]
    [[ "$output" == *"overdue"* ]]
}

@test "tg task rejects unknown subcommand" {
    run "$TG_BIN" task unknown
    [ "$status" -eq 2 ]
}
