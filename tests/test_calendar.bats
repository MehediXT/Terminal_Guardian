#!/usr/bin/env bats

load test_helper

setup() { tg_test_setup; }
teardown() { tg_test_teardown; }

@test "tg calendar --help prints usage" {
    run "$TG_BIN" calendar --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: tg calendar"* ]]
    [[ "$output" == *"--day"* ]]
}

@test "tg calendar shows the requested month with correct weekday layout" {
    run "$TG_BIN" calendar 2026-12
    [ "$status" -eq 0 ]
    [[ "$output" == *"December 2026"* ]]
    # 1 Dec 2026 is a Tuesday: with a Sunday start the first week row is padded by two cells.
    [[ "$output" == *$'\n'"            1    2    3    4    5"* ]]
    [[ "$output" == *"No task deadlines in December 2026."* ]]
}

@test "tg calendar --week-start mon moves Sunday to the end" {
    run "$TG_BIN" calendar 2026-12 --week-start mon
    [ "$status" -eq 0 ]
    [[ "$output" == *" Mo   Tu   We   Th   Fr   Sa   Su"* ]]
}

@test "tg calendar handles leap years" {
    run "$TG_BIN" calendar 2028-02
    [ "$status" -eq 0 ]
    [[ "$output" == *"29"* ]]
    run "$TG_BIN" calendar 2027-02
    [ "$status" -eq 0 ]
    [[ "$output" != *"29"* ]]
}

@test "tg calendar marks deadlines and lists tasks for a day" {
    run "$TG_BIN" task add "Calendar lab" -p high --deadline 2030-03-14T10:00
    [ "$status" -eq 0 ]
    run "$TG_BIN" calendar 2030-03
    [ "$status" -eq 0 ]
    [[ "$output" == *"14•"* ]]
    [[ "$output" == *"Calendar lab"* ]]
    run "$TG_BIN" calendar --day 2030-03-14
    [ "$status" -eq 0 ]
    [[ "$output" == *"Tasks due 2030-03-14"* ]]
    [[ "$output" == *"10:00"* ]]
    run "$TG_BIN" calendar --day 2030-03-15
    [ "$status" -eq 0 ]
    [[ "$output" == *"No tasks due this day."* ]]
}

@test "tg calendar marks completed-only days with a check" {
    run "$TG_BIN" task add "Done lab" --deadline 2030-04-02
    [ "$status" -eq 0 ]
    tg_test_sql "UPDATE tasks SET status = 'completed', completed_at = datetime('now') WHERE title = 'Done lab';"
    run "$TG_BIN" calendar 2030-04
    [ "$status" -eq 0 ]
    [[ "$output" == *" 2✓"* ]]
}

@test "tg calendar rejects invalid input" {
    run "$TG_BIN" calendar 2026-13
    [ "$status" -ne 0 ]
    run "$TG_BIN" calendar --day 2026-02-30
    [ "$status" -ne 0 ]
    run "$TG_BIN" calendar nonsense
    [ "$status" -ne 0 ]
}

@test "dashboard tab bar lists the Calendar screen" {
    run env TG_UI_COLS=120 TG_UI_ROWS=30 "$TG_BIN" dashboard --once
    [ "$status" -eq 0 ]
    [[ "$output" == *"7 Calendar"* ]]
}
