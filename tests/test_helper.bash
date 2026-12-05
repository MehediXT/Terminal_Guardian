#!/usr/bin/env bash
# Shared Bats helpers: every test runs against a throwaway SQLite database and
# never reads the developer's .env, config, state, or real PostgreSQL.

tg_test_setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    TG_BIN="$PROJECT_ROOT/bin/tg"
    TG_TEST_TMP="$(mktemp -d)"

    export TG_ENV_FILE=/dev/null
    export TG_DB_BACKEND=sqlite
    export TG_SQLITE_PATH="$TG_TEST_TMP/tg.db"
    export TG_STATE_DIR="$TG_TEST_TMP/state"
    export TG_CONFIG_DIR="$TG_TEST_TMP/config"
    export TG_DATA_DIR="$TG_TEST_TMP/data"
    export TG_LOG_FILE="$TG_TEST_TMP/tg.log"
    export TG_NOTIFICATION_ENABLED=false
    export TG_SOUND_ENABLED=false
    export NO_COLOR=1
}

tg_test_teardown() {
    [[ -n "${TG_TEST_TMP:-}" && -d "$TG_TEST_TMP" ]] && rm -rf "$TG_TEST_TMP"
    return 0
}

# Run a SQL statement against the test SQLite database.
tg_test_sql() {
    sqlite3 -noheader "$TG_SQLITE_PATH" "$1"
}
