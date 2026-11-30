#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    TG_BIN="$PROJECT_ROOT/bin/tg"
}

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
