#!/usr/bin/env bats

load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

@test "tg --help exits 0 and prints usage" {
    run "$TG_BIN" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage:"* ]]
    [[ "$output" == *"Terminal Guardian"* ]]
    for cmd in task category focus reminder calendar diary system alerts report ai completion db backup restore; do
        [[ "$output" == *"$cmd"* ]]
    done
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
    [[ "$output" == *"SQLite"* ]]
}

@test "tg rejects unknown global option" {
    run "$TG_BIN" --does-not-exist
    [ "$status" -eq 2 ]
}

@test "tg rejects unknown command" {
    run "$TG_BIN" nonexistent-command
    [ "$status" -eq 2 ]
}

@test "tg --config with a missing file is a usage error" {
    run "$TG_BIN" --config "$TG_TEST_TMP/nope" task list
    [ "$status" -eq 2 ]
}

@test "tg loads custom config file without eval" {
    local cfg="$TG_TEST_TMP/cfg"
    cat > "$cfg" <<'EOF'
TG_CPU_THRESHOLD="75"
TG_DISK_THRESHOLD='70'
EVIL=$(touch /tmp/tg-should-not-exist)
EOF
    chmod 600 "$cfg"
    run "$TG_BIN" --config "$cfg" alerts list
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU threshold:    75%"* ]]
    [[ "$output" == *"Disk threshold:   70%"* ]]
}

@test "environment variables take precedence over config and .env files" {
    local cfg="$TG_TEST_TMP/cfg" envf="$TG_TEST_TMP/.env"
    printf 'TG_CPU_THRESHOLD="75"\n' > "$cfg"
    chmod 600 "$cfg"
    run env TG_CPU_THRESHOLD=60 "$TG_BIN" --config "$cfg" alerts list
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU threshold:    60%"* ]]

    # .env must not override an exported backend/path either
    printf 'TG_DB_BACKEND=postgres\nTG_SQLITE_PATH=/nonexistent/x.db\n' > "$envf"
    run env TG_ENV_FILE="$envf" "$TG_BIN" db status
    [ "$status" -eq 0 ]
    [[ "$output" == *"Active backend : sqlite"* ]]
}

@test "validation helpers enforce valid inputs" {
    run bash -c "source '$PROJECT_ROOT/src/core/utils.sh'; source '$PROJECT_ROOT/src/core/logger.sh'; source '$PROJECT_ROOT/src/core/validation.sh'; tg_validate_positive_int 42 id && tg_validate_priority high && tg_validate_task_status pending"
    [ "$status" -eq 0 ]

    run bash -c "source '$PROJECT_ROOT/src/core/utils.sh'; source '$PROJECT_ROOT/src/core/logger.sh'; source '$PROJECT_ROOT/src/core/validation.sh'; tg_validate_positive_int 0 id"
    [ "$status" -eq 3 ]
}

@test "date-only deadlines normalize to the end of that local day" {
    run bash -c "source '$PROJECT_ROOT/src/core/utils.sh'; source '$PROJECT_ROOT/src/core/logger.sh'; source '$PROJECT_ROOT/src/core/validation.sh'; tg_normalize_datetime 2026-12-01"
    [ "$status" -eq 0 ]
    [[ "$output" == 2026-12-01T23:59:59* ]]

    run bash -c "source '$PROJECT_ROOT/src/core/utils.sh'; source '$PROJECT_ROOT/src/core/logger.sh'; source '$PROJECT_ROOT/src/core/validation.sh'; tg_normalize_datetime 2026-02-31"
    [ "$status" -eq 3 ]

    run bash -c "source '$PROJECT_ROOT/src/core/utils.sh'; source '$PROJECT_ROOT/src/core/logger.sh'; source '$PROJECT_ROOT/src/core/validation.sh'; tg_normalize_datetime '+2h'"
    [ "$status" -eq 0 ]
}

@test "db status reports the SQLite backend and table counts" {
    run "$TG_BIN" db status
    [ "$status" -eq 0 ]
    [[ "$output" == *"Active backend : sqlite"* ]]
    [[ "$output" == *"reminders"* ]]
}
