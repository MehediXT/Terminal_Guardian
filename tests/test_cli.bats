#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    TG_BIN="$PROJECT_ROOT/bin/tg"
}

@test "tg --help exits 0 and prints usage" {
    run "$TG_BIN" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage:"* ]]
    [[ "$output" == *"Terminal Guardian"* ]]
}

@test "tg --version exits 0 and prints version" {
    run "$TG_BIN" --version
    [ "$status" -eq 0 ]
    [[ "$output" == *"Terminal Guardian v"* ]]
}

@test "tg launches dashboard by default" {
    run "$TG_BIN"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Dashboard"* ]]
}

@test "tg rejects unknown global option" {
    run "$TG_BIN" --does-not-exist
    [ "$status" -eq 2 ]
}

@test "tg rejects unknown command" {
    run "$TG_BIN" nonexistent-command
    [ "$status" -eq 2 ]
}

@test "tg loads custom config file without eval" {
    local tmp_cfg
    tmp_cfg="$(mktemp)"
    chmod 600 "$tmp_cfg"
    cat <<'EOF' > "$tmp_cfg"
TG_DB_NAME="tg_test_db"
TG_CPU_THRESHOLD="75"
EOF
    run "$TG_BIN" --config "$tmp_cfg" dashboard
    rm -f "$tmp_cfg"
    [ "$status" -eq 0 ]
    [[ "$output" == *"tg_test_db"* ]]
}

@test "validation helpers enforce valid inputs" {
    run bash -c "source '$PROJECT_ROOT/src/core/utils.sh'; source '$PROJECT_ROOT/src/core/logger.sh'; source '$PROJECT_ROOT/src/core/validation.sh'; tg_validate_positive_int 42 id && tg_validate_priority high && tg_validate_task_status pending"
    [ "$status" -eq 0 ]

    run bash -c "source '$PROJECT_ROOT/src/core/utils.sh'; source '$PROJECT_ROOT/src/core/logger.sh'; source '$PROJECT_ROOT/src/core/validation.sh'; tg_validate_positive_int 0 id"
    [ "$status" -eq 3 ]
}
