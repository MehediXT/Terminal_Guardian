#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    TG_BIN="$PROJECT_ROOT/bin/tg"
}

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
