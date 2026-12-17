#!/usr/bin/env bats

load test_helper

setup() {
    tg_test_setup
    export HOME="$TG_TEST_TMP/home"
    mkdir -p "$HOME"
    # Fake editors used by "tg diary write".
    EDITORS="$TG_TEST_TMP/editors"
    mkdir -p "$EDITORS"
    printf '#!/bin/sh\nprintf "first line\\nsecond line\\n" > "$1"\n' > "$EDITORS/write"
    printf '#!/bin/sh\nprintf "more\\n" >> "$1"\n' > "$EDITORS/append"
    printf '#!/bin/sh\n: > "$1"\n' > "$EDITORS/empty"
    printf '#!/bin/sh\nexit 0\n' > "$EDITORS/noop"
    printf '#!/bin/sh\nexit 1\n' > "$EDITORS/fail"
    chmod +x "$EDITORS"/*
}
teardown() { tg_test_teardown; }

@test "tg diary --help prints usage" {
    run "$TG_BIN" diary --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: tg diary"* ]]
    [[ "$output" == *"1-2 awful"* ]]
}

@test "diary add keeps one page per day and keeps line breaks" {
    run "$TG_BIN" diary add "today is a great day" --mood 9
    [ "$status" -eq 0 ]
    run "$TG_BIN" diary add "i am improving daily"
    [ "$status" -eq 0 ]
    [ "$(tg_test_sql "SELECT COUNT(*) FROM diary_entries;")" -eq 1 ]
    run "$TG_BIN" diary show
    [ "$status" -eq 0 ]
    [[ "$output" == *"9/10 (great)"* ]]
    [[ "$output" == *$'today is a great day\ni am improving daily'* ]]
}

@test "diary mood accepts 1-10 only" {
    run "$TG_BIN" diary mood 7 --date 2026-01-15
    [ "$status" -eq 0 ]
    [[ "$output" == *"7/10 (good)"* ]]
    run "$TG_BIN" diary mood 11
    [ "$status" -ne 0 ]
    run "$TG_BIN" diary mood 0
    [ "$status" -ne 0 ]
    run "$TG_BIN" diary mood abc
    [ "$status" -ne 0 ]
    [ "$(tg_test_sql "SELECT mood FROM diary_entries WHERE entry_date = '2026-01-15';")" -eq 7 ]
}

@test "diary rejects invalid dates" {
    run "$TG_BIN" diary show 2026-02-30
    [ "$status" -ne 0 ]
    run "$TG_BIN" diary add "x" --date "not a date"
    [ "$status" -ne 0 ]
}

@test "diary text with quotes is stored safely and search ignores case" {
    run "$TG_BIN" diary add "it's a 'quoted' day; DROP TABLE tasks;" --date 2026-01-02
    [ "$status" -eq 0 ]
    run "$TG_BIN" diary add "Gym and Library" --date 2026-01-03
    run "$TG_BIN" diary search library
    [ "$status" -eq 0 ]
    [[ "$output" == *"2026-01-03"* ]]
    [[ "$output" != *"2026-01-02"* ]]
    run "$TG_BIN" diary show 2026-01-02
    [[ "$output" == *"it's a 'quoted' day; DROP TABLE tasks;"* ]]
    [ "$(tg_test_sql "SELECT COUNT(*) FROM sqlite_master WHERE name = 'tasks';")" -eq 1 ]
}

@test "diary list shows newest first with moods" {
    "$TG_BIN" diary add "older" --date 2026-01-01 --mood 3
    "$TG_BIN" diary add "newer" --date 2026-01-05 --mood 8
    run "$TG_BIN" diary list
    [ "$status" -eq 0 ]
    [[ "${lines[0]}" == 2026-01-05* ]]
    [[ "${lines[1]}" == 2026-01-01* ]]
    run "$TG_BIN" diary list --month 2026-01 --limit 1
    [ "${#lines[@]}" -eq 1 ]
}

@test "diary stats counts moods and the writing streak" {
    "$TG_BIN" diary add "a" --date today --mood 9
    "$TG_BIN" diary add "b" --date yesterday --mood 7
    "$TG_BIN" diary add "c" --date "2 days ago" --mood 2
    "$TG_BIN" diary add "d" --date "10 days ago" --mood 5
    run "$TG_BIN" diary stats
    [ "$status" -eq 0 ]
    [[ "$output" == *"4 of 30 days"* ]]
    [[ "$output" == *"5.8 / 10"* ]]
    [[ "$output" == *"1 great, 1 good, 1 okay, 0 bad, 1 awful"* ]]
    [[ "$output" == *"3 day(s) in a row (best: 3)"* ]]
}

@test "diary write saves what the editor wrote" {
    run env VISUAL="" EDITOR="$EDITORS/write" "$TG_BIN" diary write 2026-02-01 </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *"Saved your diary for 2026-02-01"* ]]
    run env VISUAL="" EDITOR="$EDITORS/append" "$TG_BIN" diary write 2026-02-01 --mood 6 </dev/null
    [ "$status" -eq 0 ]
    run "$TG_BIN" diary show 2026-02-01
    [[ "$output" == *$'first line\nsecond line\nmore'* ]]
    [[ "$output" == *"6/10"* ]]
}

@test "diary write never wipes a page or saves on editor errors" {
    "$TG_BIN" diary add "keep me" --date 2026-03-01
    run env VISUAL="" EDITOR="$EDITORS/empty" "$TG_BIN" diary write 2026-03-01 </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *"nothing was changed"* ]]
    run env VISUAL="" EDITOR="$EDITORS/noop" "$TG_BIN" diary write 2026-03-01 </dev/null
    [[ "$output" == *"No changes"* ]]
    run env VISUAL="" EDITOR="$EDITORS/fail" "$TG_BIN" diary write 2026-03-01 </dev/null
    [ "$status" -ne 0 ]
    run "$TG_BIN" diary show 2026-03-01
    [[ "$output" == *"keep me"* ]]
}

@test "diary delete needs --yes when not interactive" {
    "$TG_BIN" diary add "bye" --date 2026-04-01
    run "$TG_BIN" diary delete 2026-04-01 < /dev/null
    [ "$status" -ne 0 ]
    run "$TG_BIN" diary delete 2026-04-01 --yes
    [ "$status" -eq 0 ]
    [ "$(tg_test_sql "SELECT COUNT(*) FROM diary_entries;")" -eq 0 ]
}

@test "diary export writes a private Markdown file" {
    "$TG_BIN" diary add "first day" --date 2026-05-01 --mood 8
    "$TG_BIN" diary add "second day" --date 2026-05-02
    run "$TG_BIN" diary export -o "$TG_TEST_TMP/out.md"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Exported 2 entries"* ]]
    grep -q "^## Friday, 1 May 2026" "$TG_TEST_TMP/out.md"
    grep -q "8/10 (good)" "$TG_TEST_TMP/out.md"
    [ "$(stat -c %a "$TG_TEST_TMP/out.md")" = "600" ]
}

@test "dashboard diary screen lists entries and the calendar shows moods" {
    "$TG_BIN" diary add "dashboard entry" --date "$(date +%Y-%m)-10" --mood 3
    for view in 8 7; do
        run env TG_UI_COLS=120 TG_UI_ROWS=34 bash -c '
            source "$1"; tg_config_load ""
            tg_load_module alerts/notifications.sh; tg_load_module productivity/focus.sh
            tg_load_module productivity/calendar.sh; tg_load_module productivity/diary.sh
            tg_load_module ui/dashboard.sh
            _tg_ui_init_colors; _tg_ui_collect_system_metrics; _tg_ui_collect_db_data 10 false ""
            _tg_ui_focus_init; _tg_ui_cal_today; _UI_CAL_D=10
            _UI_DIARY_IDX=1
            _tg_ui_render_screen "$2" 0 "" false ""' _ "$TG_BIN" "$view"
        [ "$status" -eq 0 ]
        if [ "$view" = 8 ]; then
            [[ "$output" == *"Today · not written yet"* ]]
            [[ "$output" == *"dashboard entry"* ]]
            [[ "$output" == *"3/10 bad"* ]]
        else
            [[ "$output" == *"10 ●3"* ]]
        fi
    done
}

@test "diary remind sets, shows and turns off the reminder time" {
    run "$TG_BIN" diary remind
    [[ "$output" == *"off"* ]]
    run "$TG_BIN" diary remind 9:30
    [ "$status" -eq 0 ]
    grep -qx 'TG_DIARY_REMIND_AT="09:30"' "$TG_CONFIG_DIR/config"
    run "$TG_BIN" diary remind
    [[ "$output" == *"every day at 09:30"* ]]
    run "$TG_BIN" diary remind 24:00
    [ "$status" -ne 0 ]
    run "$TG_BIN" diary remind 7pm
    [ "$status" -ne 0 ]
    run "$TG_BIN" diary remind off
    [ "$status" -eq 0 ]
    grep -qx 'TG_DIARY_REMIND_AT=""' "$TG_CONFIG_DIR/config"
}

_remind_check() {
    run env TG_DIARY_REMIND_AT="${1}" bash -c '
        source "$1"; tg_config_load ""
        tg_load_module alerts/notifications.sh
        tg_load_module productivity/calendar.sh; tg_load_module productivity/diary.sh
        if tg_diary_remind_check "$2"; then echo SENT; else echo QUIET; fi' _ "$TG_BIN" "${2:-}"
}

@test "diary reminder waits for its time and fires once a day" {
    _remind_check 22:00 21:59
    [ "$output" = "QUIET" ]
    _remind_check 22:00 22:00
    [ "$output" = "SENT" ]
    _remind_check 22:00 23:30
    [ "$output" = "QUIET" ]
    [ "$(cat "$TG_STATE_DIR/diary_reminded")" = "$(date +%F)" ]
}

@test "diary reminder stays quiet once today has text, or when off" {
    _remind_check "" 23:00
    [ "$output" = "QUIET" ]
    _remind_check "bad" 23:00
    [ "${lines[${#lines[@]}-1]}" = "QUIET" ]
    [[ "$output" == *"expected HH:MM"* ]]
    "$TG_BIN" diary mood 6 >/dev/null
    _remind_check 22:00 23:00
    [ "$output" = "SENT" ]
    rm -f "$TG_STATE_DIR/diary_reminded"
    "$TG_BIN" diary add "wrote my page" >/dev/null
    _remind_check 22:00 23:00
    [ "$output" = "QUIET" ]
}

@test "the alerts check sends the diary reminder" {
    run env TG_DIARY_REMIND_AT=00:00 "$TG_BIN" alerts check
    [ "$status" -eq 0 ]
    [[ "$output" == *"Diary reminder sent"* ]]
    run env TG_DIARY_REMIND_AT=00:00 "$TG_BIN" alerts check
    [[ "$output" != *"Diary reminder sent"* ]]
}
