#!/usr/bin/env bash
# Local AI assistant CLI handler (Phase 7).

if [[ -n "${_TG_AI_ASSISTANT_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_AI_ASSISTANT_LOADED=1

tg_ai_usage() {
    cat <<'EOF'
Usage: tg ai <subcommand>

Subcommands:
  chat            Start an interactive local AI chat
  plan            Suggest a daily plan from tasks
  breakdown <id>  Break down a task into smaller steps
  review          Review completed tasks and focus history
  explain-system  Explain current system metrics in plain language
EOF
}

tg_ai_cmd() {
    local subcmd="${1:-plan}"
    shift || true

    case "$subcmd" in
        -h|--help|help)
            tg_ai_usage
            ;;
        chat|plan|breakdown|review|explain-system)
            tg_log_warn "tg ai $subcmd is scheduled for Phase 7 (Local AI integration)."
            return "$TG_EXIT_OK"
            ;;
        *)
            tg_log_error "Unknown ai subcommand: $subcmd"
            tg_ai_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
