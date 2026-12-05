#!/usr/bin/env bats

load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

_frame() {
    run env TG_UI_COLS="${1:-100}" TG_UI_ROWS="${2:-24}" "$TG_BIN" dashboard --once
}

@test "dashboard frame fills exactly the terminal size" {
    for size in "80 22" "100 24" "140 40"; do
        set -- $size
        _frame "$1" "$2"
        [ "$status" -eq 0 ]
        [ "${#lines[@]}" -eq "$2" ]
        local line plain
        for line in "${lines[@]}"; do
            plain="${line//$'\033'\[K/}"
            [ "${#plain}" -le "$1" ]
        done
    done
}

@test "dashboard draws rounded frame, tab bar, panel titles and status bar" {
    _frame 120 30
    [ "$status" -eq 0 ]
    [[ "${lines[0]}" == "╭─ ◆ Terminal Guardian"* ]]
    [[ "$output" == *"1 Dashboard"* ]]
    [[ "$output" == *"Today's Tasks"* ]]
    [[ "$output" == *"Recent Activity"* ]]
    [[ "$output" == *"NORMAL"* ]]
    [[ "$output" == *"╰"* ]]
}

@test "every theme renders without errors" {
    local t
    for t in default nord gruvbox mono; do
        run env TG_UI_THEME="$t" TG_UI_COLOR=always TG_UI_COLS=100 TG_UI_ROWS=24 "$TG_BIN" dashboard --once
        [ "$status" -eq 0 ]
        [[ "$output" == *"Terminal Guardian"* ]]
    done
}

@test "config values may carry inline comments" {
    mkdir -p "$TG_CONFIG_DIR"
    cat > "$TG_CONFIG_DIR/config" <<'CFG'
TG_OLLAMA_MODEL=""            # empty = first installed model
TG_CALENDAR_WEEK_START="mon"   # first column
TG_FOCUS_MINUTES=25 # short sessions
CFG
    chmod 600 "$TG_CONFIG_DIR/config"
    run "$TG_BIN" calendar 2026-12
    [ "$status" -eq 0 ]
    [[ "$output" == *" Mo   Tu   We"* ]]
    [[ "$output" != *"Ignoring"* ]]
}

@test "tg ai help documents the RAM commands" {
    run "$TG_BIN" ai --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"unload"* ]]
    [[ "$output" == *"load [model]"* ]]
    [[ "$output" == *"server"* ]]
}

@test "tg ai unload/ps fail cleanly when Ollama is unreachable" {
    export TG_OLLAMA_HOST="http://127.0.0.1:9"
    run "$TG_BIN" ai unload
    [ "$status" -ne 0 ]
    [[ "$output" == *"not reachable"* ]]
    run "$TG_BIN" ai ps
    [ "$status" -ne 0 ]
}

@test "focus screen shows the big clock, presets and break settings" {
    run env TG_UI_COLS=110 TG_UI_ROWS=26 bash -c '
        source "$1"; tg_config_load ""
        tg_load_module alerts/notifications.sh; tg_load_module productivity/focus.sh
        tg_load_module productivity/calendar.sh; tg_load_module ui/dashboard.sh
        _tg_ui_init_colors; _tg_ui_collect_system_metrics; _tg_ui_collect_db_data 10 false ""
        _tg_ui_focus_init; _tg_ui_cal_today
        _tg_ui_render_screen 3 0 "" false ""' _ "$TG_BIN"
    [ "$status" -eq 0 ]
    [[ "$output" == *"█"* ]]
    [[ "$output" == *"pomodoro 25m"* ]]
    [[ "$output" == *"Breaks"* ]]
}

@test "calendar screen draws a full month grid with tasks in the day boxes" {
    run "$TG_BIN" task add "Grid task" --deadline "$(date +%Y-%m)-15T10:00"
    [ "$status" -eq 0 ]
    run env TG_UI_COLS=120 TG_UI_ROWS=34 bash -c '
        source "$1"; tg_config_load ""
        tg_load_module alerts/notifications.sh; tg_load_module productivity/focus.sh
        tg_load_module productivity/calendar.sh; tg_load_module ui/dashboard.sh
        _tg_ui_init_colors; _tg_ui_collect_system_metrics; _tg_ui_collect_db_data 10 false ""
        _tg_ui_focus_init; _tg_ui_cal_today
        _tg_ui_render_screen 7 0 "" false ""' _ "$TG_BIN"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Mon"* && "$output" == *"Sat"* ]]
    [[ "$output" == *"┼"* ]]
    [[ "$output" == *"Grid task"* ]]
}
