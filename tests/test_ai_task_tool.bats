#!/usr/bin/env bats

setup() {
    if ! command -v jq >/dev/null 2>&1; then skip "jq is required"; fi
    # shellcheck source=src/ai/task-tool.sh
    source "$BATS_TEST_DIRNAME/../src/ai/task-tool.sh"
}

@test "AI task tool accepts one structured proposal" {
    run tg_ai_task_extract '{"message":{"tool_calls":[{"function":{"name":"create_task","arguments":{"title":"Update GPU driver","due_date":"2026-12-19"}}}]}}'
    [ "$status" -eq 0 ]
    [ "$(jq -r .title <<< "$output")" = "Update GPU driver" ]
}

@test "AI task tool rejects unavailable, unrecognized and repeated calls" {
    run tg_ai_task_extract '{"message":{"content":"A task idea"}}'
    [ "$status" -ne 0 ]
    run tg_ai_task_extract '{"message":{"tool_calls":[{"function":{"name":"run_shell","arguments":{}}}]}}'
    [ "$status" -ne 0 ]
    run tg_ai_task_extract '{"message":{"tool_calls":[{},{}]}}'
    [ "$status" -ne 0 ]
}

@test "AI task tool rejects bad fields, control characters and invalid dates" {
    run tg_ai_task_validate '{"title":"x","due_date":"","other":"y"}'
    [ "$status" -ne 0 ]
    run tg_ai_task_validate '{"title":"x\u001b[2J","due_date":""}'
    [ "$status" -ne 0 ]
    run tg_ai_task_validate '{"title":"x","due_date":"2026-02-31"}'
    [ "$status" -ne 0 ]
    run tg_ai_task_validate '{"title":"x","due_date":"tomorrow"}'
    [ "$status" -ne 0 ]
}

@test "AI task tool passes model title as literal data to the task module" {
    tg_load_module() { [ "$1" = "productivity/tasks.sh" ]; }
    tg_task_add() { printf '<%s>\n' "$@"; }
    run tg_ai_task_commit '{"title":"--priority critical; $(literal)","due_date":"2026-12-19"}'
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = '<--title>' ]
    [ "${lines[1]}" = '<--priority critical; $(literal)>' ]
    [ "${lines[2]}" = '<--deadline>' ]
    [ "${lines[3]}" = '<2026-12-19>' ]
}
