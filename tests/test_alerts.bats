#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    TG_BIN="$PROJECT_ROOT/bin/tg"
}

@test "tg alerts --help prints alerts subcommands" {
    run "$TG_BIN" alerts --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"list"* ]]
    [[ "$output" == *"check"* ]]
}

@test "tg alerts list shows configured thresholds" {
    run "$TG_BIN" alerts list
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU threshold:"* ]]
}
