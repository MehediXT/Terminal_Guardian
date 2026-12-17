#!/usr/bin/env bats

load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

@test "daily report summarises tasks and focus" {
    "$TG_BIN" task add "Done today" -c Study >/dev/null
    "$TG_BIN" task complete 1 >/dev/null
    tg_test_sql "INSERT INTO focus_sessions (planned_minutes, actual_seconds, status, ended_at) VALUES (25, 1500, 'completed', strftime('%Y-%m-%dT%H:%M:%SZ','now'));"

    run "$TG_BIN" report daily
    [ "$status" -eq 0 ]
    [[ "$output" == *"Completed        : 1"* ]]
    [[ "$output" == *"Done today"* ]]
    [[ "$output" == *"25m 0s"* ]]
}

@test "weekly report lists seven days and category totals" {
    "$TG_BIN" task add "Weekly item" -c Study >/dev/null
    "$TG_BIN" task complete 1 >/dev/null

    run "$TG_BIN" report weekly
    [ "$status" -eq 0 ]
    [ "$(grep -cE '^  [0-9]{4}-[0-9]{2}-[0-9]{2} ' <<< "$output")" -eq 7 ]
    [[ "$output" == *"Study"* ]]
}

@test "report validates --date" {
    run "$TG_BIN" report daily --date 2026-13-40
    [ "$status" -eq 3 ]
    run "$TG_BIN" report daily --date yesterday
    [ "$status" -eq 0 ]
}

@test "ai commands fail cleanly when Ollama is not reachable" {
    run env TG_OLLAMA_HOST=http://127.0.0.1:59998 "$TG_BIN" ai plan
    [ "$status" -ne 0 ]
    [[ "$output" == *"not reachable"* || "$output" == *"not found"* ]]

    run env TG_OLLAMA_HOST=http://example.com:11434 "$TG_BIN" ai plan
    [ "$status" -eq 3 ]
    [[ "$output" == *"not a local address"* ]]
}

@test "daily report shows the day's diary mood and first line" {
    run "$TG_BIN" report daily
    [ "$status" -eq 0 ]
    [[ "$output" == *"No diary entry for this day"* ]]
    "$TG_BIN" diary add "finished the OS lab" --mood 9 >/dev/null
    "$TG_BIN" diary add "and went to the gym" >/dev/null
    run "$TG_BIN" report daily
    [ "$status" -eq 0 ]
    [[ "$output" == *"Diary"* ]]
    [[ "$output" == *"9/10 (great)"* ]]
    [[ "$output" == *"finished the OS lab (+1 more line"* ]]
}

@test "weekly report lists each day's mood and the week's average" {
    "$TG_BIN" diary add "good" --date today --mood 8 >/dev/null
    "$TG_BIN" diary add "bad" --date "2 days ago" --mood 3 >/dev/null
    "$TG_BIN" diary add "no mood" --date "3 days ago" >/dev/null
    run "$TG_BIN" report weekly
    [ "$status" -eq 0 ]
    [[ "$output" == *"MOOD"* ]]
    [[ "$output" == *"Average mood   : 5.5 / 10 (okay) over 2 rated day(s); diary written 3 of 7 days"* ]]
    [[ "$output" == *"Hardest day"*"(3/10)"* ]]
    local today_line
    today_line="$(grep "^  $(date +%F)" <<< "$output")"
    [[ "$today_line" == *" 8  "* ]]
}

@test "reports screen shows today's mood and the 7-day average" {
    "$TG_BIN" diary add "x" --mood 7 >/dev/null
    run env TG_UI_COLS=110 TG_UI_ROWS=26 bash -c '
        source "$1"; tg_config_load ""
        tg_load_module alerts/notifications.sh; tg_load_module productivity/focus.sh
        tg_load_module productivity/calendar.sh; tg_load_module productivity/diary.sh
        tg_load_module ui/dashboard.sh
        _tg_ui_init_colors; _tg_ui_collect_system_metrics; _tg_ui_collect_db_data 10 false ""
        _tg_ui_focus_init; _tg_ui_cal_today
        _tg_ui_render_screen 6 0 "" false ""' _ "$TG_BIN"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Mood (today)            : 7/10 good"* ]]
    [[ "$output" == *"avg 7.0/10"*"diary written 1 of 7 days"* ]]
}

@test "daily and weekly reports handle days with no diary entries" {
    run "$TG_BIN" report daily --date 2026-01-10
    [ "$status" -eq 0 ]
    [[ "$output" == *"Daily report"* ]]
    [[ "$output" == *"No diary entry for this day."* ]]

    run "$TG_BIN" report weekly --date 2026-01-10
    [ "$status" -eq 0 ]
    [[ "$output" == *"Weekly report"* ]]
    [[ "$output" == *"no moods this week"* ]]
}
