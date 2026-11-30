#!/usr/bin/env bash
# Focus session tracking module for Terminal Guardian (Phase 4).

if [[ -n "${_TG_PRODUCTIVITY_FOCUS_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_PRODUCTIVITY_FOCUS_LOADED=1

tg_focus_usage() {
    cat <<'EOF'
Usage: tg focus <subcommand> [options]

Subcommands:
  start      Start a focus session (--task <id> --minutes <n>)
  pause      Pause the active focus session
  resume     Resume a paused focus session
  stop       Stop and record the active focus session
  history    Show focus session history
EOF
}

tg_focus_cmd() {
    local subcmd="${1:-history}"
    shift || true

    case "$subcmd" in
        -h|--help|help)
            tg_focus_usage
            ;;
        start|pause|resume|stop|history)
            tg_log_warn "tg focus $subcmd is scheduled for Phase 4 (Focus manager)."
            return "$TG_EXIT_OK"
            ;;
        *)
            tg_log_error "Unknown focus subcommand: $subcmd"
            tg_focus_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
