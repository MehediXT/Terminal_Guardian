#!/usr/bin/env bash
# Task CRUD and query module for Terminal Guardian (Phase 3).

if [[ -n "${_TG_PRODUCTIVITY_TASKS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_TASKS_LOADED=1

tg_task_usage() {
    cat <<'EOF'
Usage: tg task <subcommand> [options]

Subcommands:
  add        Create a new task
  list       List tasks
  today      Show today's tasks
  show       Show details for a task ID
  update     Update an existing task
  complete   Mark a task as completed
  delete     Delete a task
  overdue    List overdue tasks
EOF
}

tg_task_cmd() {
    local subcmd="${1:-list}"
    shift || true

    case "$subcmd" in
        -h|--help|help)
            tg_task_usage
            ;;
        add|list|today|show|update|complete|delete|overdue)
            tg_log_warn "tg task $subcmd is scheduled for Phase 3 (Productivity manager)."
            return "$TG_EXIT_OK"
            ;;
        *)
            tg_log_error "Unknown task subcommand: $subcmd"
            tg_task_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
