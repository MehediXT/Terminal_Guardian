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

_display_width() {
    if command -v python3 >/dev/null 2>&1; then
        python3 -c '
import sys, unicodedata
s = sys.argv[1]
w = 0
prev = False
for ch in s:
    cp = ord(ch)
    if cp == 0xFE0F:
        if prev:
            w += 1
        prev = False
        continue
    cat = unicodedata.category(ch)
    if cat in ("Mn", "Me", "Cf") or (0x1F3FB <= cp <= 0x1F3FF):
        cw = 0
    elif unicodedata.east_asian_width(ch) in ("W", "F"):
        cw = 2
    else:
        cw = 1
    w += cw
    prev = (cp >= 0x2000 and cw == 1)
print(w)
' "$1"
    else
        printf '%s\n' "$1" | LC_ALL=C.UTF-8 wc -L
    fi
}

@test "emoji, Bangla and CJK text keep the dashboard border in line" {
    "$TG_BIN" task add "Gym 💪 then rest 😊" -p high --deadline today >/dev/null
    "$TG_BIN" task add "আজ ভালো দিন, অনেক কাজ শেষ করেছি এবং আমি প্রতিদিন উন্নতি করছি" --deadline today >/dev/null
    "$TG_BIN" task add "日本語のタスクとても長いタイトルです日本語のタスクとても長いタイトルです" --deadline today >/dev/null
    "$TG_BIN" diary add "great day 😊 আজ ভালো দিন 日本語" --mood 9 >/dev/null
    local view out line width bordered
    for view in 1 2 8; do
        out="$(env TG_UI_COLS=100 TG_UI_ROWS=24 bash -c '
            source "$1"; tg_config_load ""
            tg_load_module alerts/notifications.sh; tg_load_module productivity/focus.sh
            tg_load_module productivity/calendar.sh; tg_load_module productivity/diary.sh
            tg_load_module ui/dashboard.sh
            _tg_ui_init_colors; _tg_ui_collect_system_metrics; _tg_ui_collect_db_data 200 true ""
            _tg_ui_focus_init; _tg_ui_cal_today
            _tg_ui_render_screen "$2" 0 "" true ""' _ "$TG_BIN" "$view")"
        [[ "$out" == *"💪"* || "$view" == 8 ]]
        bordered=0
        while IFS= read -r line; do
            line="${line//$'\033'\[K/}"
            [[ "$line" == "│"* ]] || continue
            width="$(_display_width "$line")"
            if [ "$width" -ne 100 ]; then
                echo "view $view: line is $width columns wide: $line"
                return 1
            fi
            bordered=$(( bordered + 1 ))
        done <<< "$out"
        [ "$bordered" -gt 10 ]
    done
}

@test "display width counts wide, zero-width and emoji sequences" {
    run bash -c '
        source "$1/src/ui/dashboard.sh"
        for t in "abc" "│●▸" "😊x" "日本" "❤️" "👍🏽" "ভালো" "a͡b"; do
            _tg_ui_widthv w "$t"; printf "%s=%s\n" "$t" "$w"
        done
        _tg_ui_truncv cut "😊😊😊😊" 4; _tg_ui_widthv cw "$cut"; printf "cut=%s:%s\n" "$cut" "$cw"
        _tg_ui_truncv cjk "日本語のタスク" 6; _tg_ui_widthv cjkw "$cjk"; printf "cjk=%s:%s\n" "$cjk" "$cjkw"
        _tg_ui_truncv bn "উন্নতি করছি" 5; _tg_ui_widthv bnw "$bn"; printf "bn=%s:%s\n" "$bn" "$bnw"' _ "$PROJECT_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"abc=3"* ]]
    [[ "$output" == *"│●▸=3"* ]]
    [[ "$output" == *"😊x=3"* ]]
    [[ "$output" == *"日本=4"* ]]
    [[ "$output" == *"❤️=2"* ]]
    [[ "$output" == *"👍🏽=2"* ]]
    [[ "$output" == *"ভালো=4"* ]]
    [[ "$output" == *"a͡b=2"* ]]
    [[ "$output" == *"cut=😊… :4"* ]]
    [[ "$output" == *"cjk=日本… :6"* ]]
    [[ "$output" == *"bn=উন্নত…:5"* ]]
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
    [[ "$output" == *"No focus sessions yet."* ]]
    [[ "$output" != *"(0 rows)"* ]]
    [[ "$output" != *"t to pick by ID"* ]]
    [[ "$output" != *"n type any"* ]]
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


@test "long model alias leaves shortcut room in a narrow dashboard footer" {
    local model="local/especially-long-model-name-for-a-narrow-terminal:latest"
    run env TG_UI_COLS=80 TG_UI_ROWS=22 TG_OLLAMA_MODEL="$model" TG_UI_COLOR=never "$TG_BIN" dashboard --once
    [ "$status" -eq 0 ]
    local footer="${lines[${#lines[@]}-1]}"
    [[ "$footer" == *"j/k Move"* ]]
    [[ "$footer" == *"a Add"* ]]
    [[ "$footer" == *"local/especially-lo…"* ]]
    footer="${footer//$'\033'\[K/}"
    [ "$(_display_width "$footer")" -eq 80 ]
}

@test "dashboard corners, tabs and panel junctions use the final column" {
    for size in "80 22" "128 32"; do
        set -- $size
        _frame "$1" "$2"
        [ "$status" -eq 0 ]
        local line width
        for line in "${lines[@]}"; do
            line="${line//$'\033'\[K/}"
            case "$line" in
                '╭'* | '├'* | '│'* | '╰'*)
                    width="$(_display_width "$line")"
                    [ "$width" -eq "$1" ]
                    ;;
            esac
        done
    done
}

@test "SGR mouse sequences parse click, wheel and ignored events" {
    run bash -c '
        source "$1/src/ui/dashboard.sh"
        printf "\033[<0;12;2M" | { _tg_ui_read_key k 0.2; echo "$k:$_UI_MOUSE_X:$_UI_MOUSE_Y:$_UI_MOUSE_ACTION"; }
        printf "\033[<64;10;6M" | { _tg_ui_read_key k 0.2; echo "$k:$_UI_MOUSE_X:$_UI_MOUSE_Y"; }
        printf "\033[<65;10;6M" | { _tg_ui_read_key k 0.2; echo "$k:$_UI_MOUSE_X:$_UI_MOUSE_Y"; }
        printf "\033[<0;12;2m" | { _tg_ui_read_key k 0.2; echo "$k"; }
        printf "\033[<2;12;2M" | { _tg_ui_read_key k 0.2; echo "$k"; }
    ' _ "$BATS_TEST_DIRNAME/.."
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "MOUSE_CLICK:12:2:press" ]
    [ "${lines[1]}" = "MOUSE_WHEEL_UP:10:6" ]
    [ "${lines[2]}" = "MOUSE_WHEEL_DOWN:10:6" ]
    [ "${lines[3]}" = "MOUSE_IGNORE" ]
    [ "${lines[4]}" = "MOUSE_IGNORE" ]
}

@test "tab bar click selects the matching screen and TG_UI_MOUSE=false disables tracking" {
    run env TG_UI_COLS=120 TG_UI_ROWS=32 bash -c '
        source "$1"; tg_config_load ""
        tg_load_module ui/dashboard.sh
        _tg_ui_init_colors
        _tg_ui_build_tabbar out 116 "1" "" ""
        [ "${#_UI_TAB_HITBOXES[@]}" -eq 10 ]
        active_view="1" selected_idx=0 show_all_tasks="false" search_query=""
        _tg_ui_refresh_data() { echo "refresh:$1"; }
        IFS=":" read -r tkey x1 x2 <<< "${_UI_TAB_HITBOXES[1]}"
        _UI_MOUSE_X="$x1"; _UI_MOUSE_Y=2
        _tg_ui_handle_mouse MOUSE_CLICK
        echo "view:$active_view"
        TG_UI_MOUSE=false
        _tg_ui_mouse_enabled && echo "enabled" || echo "disabled"
    ' _ "$TG_BIN"
    [ "$status" -eq 0 ]
    [[ "$output" == *"refresh:2"* ]]
    [[ "$output" == *"view:2"* ]]
    [[ "$output" == *"disabled"* ]]
}

@test "clicking task rows selects and toggles; wheel scrolls diary entry pane" {
    run bash -c '
        source "$1/src/ui/dashboard.sh"
        active_view="1" selected_idx=0 show_all_tasks="false" search_query=""
        _UI_TASK_ROWS=("1" "2" "3")
        _UI_TASKS_Y1=4 _UI_TASKS_Y2=8 _UI_TASKS_X2=50 _UI_TASKS_OFFSET=0
        _tg_ui_toggle_selected_task() { echo "toggle:$1"; }
        _tg_ui_refresh_data() { :; }
        _UI_MOUSE_X=10 _UI_MOUSE_Y=5
        _tg_ui_handle_mouse MOUSE_CLICK
        echo "sel1:$selected_idx"
        _tg_ui_handle_mouse MOUSE_CLICK
        active_view="8" _UI_DIARY_TWO="true" _UI_DIARY_LIST_X2=35 _UI_DIARY_SCROLL=0
        _UI_MOUSE_X=45 _UI_MOUSE_Y=10
        _tg_ui_handle_mouse MOUSE_WHEEL_DOWN
        echo "scroll:$_UI_DIARY_SCROLL"
        _tg_ui_handle_mouse MOUSE_WHEEL_UP
        echo "scroll_up:$_UI_DIARY_SCROLL"
    ' _ "$BATS_TEST_DIRNAME/.."
    [ "$status" -eq 0 ]
    [[ "$output" == *"sel1:1"* ]]
    [[ "$output" == *"toggle:1"* ]]
    [[ "$output" == *"scroll:3"* ]]
    [[ "$output" == *"scroll_up:0"* ]]
}

@test "_tg_ui_prompt works without cursor_position under set -u" {
    run bash -c '
        set -euo pipefail
        source "$1/src/ui/dashboard.sh"
        set +e
        _tg_ui_tty_raw() { :; }
        _tg_ui_mouse_on() { :; }
        _tg_ui_mouse_off() { :; }
        ans=""
        printf "hello\n" | { _tg_ui_prompt ans "Prompt: "; printf "ANS=%s\n" "$ans"; }
    ' _ "$BATS_TEST_DIRNAME/.."
    [ "$status" -eq 0 ]
    [[ "$output" == *"ANS=hello"* ]]
}

@test "AI screen renders anchored composer and formats markdown replies" {
    run env TG_UI_COLS=100 TG_UI_ROWS=26 TG_UI_COLOR=never bash -c '
        source "$1"; tg_config_load ""
        tg_load_module ui/dashboard.sh
        _tg_ui_init_colors
        _UI_CACHE_OUT="Online"$'\''\x1f'\''"lfm3:1.7b"$'\''\x1f'\''"lfm3:1.7b 1G"
        _tg_ui_cached() { :; }
        _DB_ONLINE="true" _DB_ACTIVE_BACKEND="sqlite" _BREAK_ACTIVE="false" _FOCUS_STATE="idle"
        _UI_AI_SCROLL=0 _UI_AI_INPUT_ROW=0
        _UI_AI_HISTORY=("user"$'\''\x1f'\''"which task first?" "assistant"$'\''\x1f'\''"**#19** Review \`notes\`")
        _tg_ui_render_screen 5 0 "" false ""
    ' _ "$TG_BIN"
    [ "$status" -eq 0 ]
    [[ "$output" == *"You"* ]]
    [[ "$output" == *"which task first?"* ]]
    [[ "$output" == *"#19 Review notes"* ]]
    [[ "$output" != *"**#19**"* ]]
    [[ "$output" == *"> Ask anything…"* ]]
}

@test "AI screen keeps multi-turn history and scrolls up/down" {
    run env TG_UI_COLS=90 TG_UI_ROWS=22 TG_UI_COLOR=never bash -c '
        source "$1"; tg_config_load ""
        tg_load_module ui/dashboard.sh
        _tg_ui_init_colors
        _UI_CACHE_OUT="Online"$'\''\x1f'\''"lfm3:1.7b"$'\''\x1f'\''"lfm3:1.7b 1G"
        _tg_ui_cached() { :; }
        _DB_ONLINE="true" _DB_ACTIVE_BACKEND="sqlite" _BREAK_ACTIVE="false" _FOCUS_STATE="idle"
        active_view="5" _UI_AI_SCROLL=0 _UI_AI_INPUT_ROW=0
        _UI_AI_HISTORY=(
            "user"$'\''\x1f'\''"FIRST_QUESTION"
            "assistant"$'\''\x1f'\''"FIRST_REPLY"
            "user"$'\''\x1f'\''"SECOND_QUESTION"
            "assistant"$'\''\x1f'\''"$(printf "line %s\n" 1 2 3 4 5 6 7 8 9 10 11 12)LATEST_REPLY"
        )
        _tg_ui_render_screen 5 0 "" false ""
        echo "===SCROLLED==="
        _UI_AI_SCROLL=20
        _tg_ui_render_screen 5 0 "" false ""
        echo "===WHEEL==="
        _tg_ui_handle_move DOWN
        _tg_ui_handle_move DOWN
        echo "AFTER_DOWN=$_UI_AI_SCROLL"
    ' _ "$TG_BIN"
    [ "$status" -eq 0 ]
    local bottom="${output%%===SCROLLED===*}"
    local rest="${output#*===SCROLLED===}"
    local top="${rest%%===WHEEL===*}"
    [[ "$bottom" == *"LATEST_REPLY"* ]]
    [[ "$top" == *"FIRST_QUESTION"* ]]
    [[ "$top" == *"FIRST_REPLY"* ]]
    [[ "$top" == *"lines above latest"* ]]
    [[ "$rest" == *"AFTER_DOWN="* ]]
}

@test "AI screen renders streaming text inline before final commit" {
    run env TG_UI_COLS=90 TG_UI_ROWS=22 TG_UI_COLOR=never bash -c '
        source "$1"; tg_config_load ""
        tg_load_module ui/dashboard.sh
        _tg_ui_init_colors
        _UI_CACHE_OUT="Online"$'\''\x1f'\''"lfm3:1.7b"$'\''\x1f'\''"lfm3:1.7b 1G"
        _tg_ui_cached() { :; }
        _DB_ONLINE="true" _DB_ACTIVE_BACKEND="sqlite" _BREAK_ACTIVE="false" _FOCUS_STATE="idle"
        _UI_AI_SCROLL=0 _UI_AI_INPUT_ROW=0
        _UI_AI_HISTORY=("user"$'\''\x1f'\''"hi")
        _UI_AI_THINKING="true" _UI_AI_STREAM_TEXT="**Partial** reply so far"
        _tg_ui_render_screen 5 0 "" false ""
    ' _ "$TG_BIN"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Partial reply so far"* ]]
    [[ "$output" != *"**Partial**"* ]]
    [[ "$output" != *"Thinking…"* ]]
    [[ "$output" == *"Waiting for"* ]]
}

@test "focus timer formats mm:ss cleanly, AI formats italics, and process list skips self-sampling" {
    run bash -c '
        source "$1/src/ui/dashboard.sh"
        TG_UI_COLOR=never _tg_ui_init_colors
        echo "MMSS=$(_tg_ui_focus_format_mmss 2375)"
        _tg_ui_ai_format_linev out "*Other upcoming items:* and * keep * bullet"
        echo "MD=$out"
        _tg_ui_q_processes 10 | awk "NR>1 {print \$3}"
    ' _ "$BATS_TEST_DIRNAME/.."
    [ "$status" -eq 0 ]
    [[ "$output" == *"MMSS=39:35"* ]]
    [[ "$output" == *"MD=Other upcoming items: and * keep * bullet"* ]]
    [[ "$output" != *$'\n'"ps"$'\n'* ]]
    [[ "$output" != *$'\n'"head"$'\n'* ]]
}
