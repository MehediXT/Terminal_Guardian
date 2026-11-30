#!/usr/bin/env bash
# Alert evaluation and CLI handler (Phase 6).

if [[ -n "${_TG_ALERTS_CHECKER_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_ALERTS_CHECKER_LOADED=1

tg_alerts_usage() {
    cat <<'EOF'
Usage: tg alerts <subcommand>

Subcommands:
  list       Show configured alert rules
  history    Show recent alert events
  config     Show threshold configuration
  check      Run a single alert evaluation pass (used by systemd timer)
EOF
}

tg_alerts_cmd() {
    local subcmd="${1:-list}"
    shift || true

    case "$subcmd" in
        -h|--help|help)
            tg_alerts_usage
            ;;
        list|config)
            tg_alerts_list_rules
            ;;
        history|check)
            tg_log_warn "tg alerts $subcmd is scheduled for Phase 6 (Alerts and notifications)."
            return "$TG_EXIT_OK"
            ;;
        *)
            tg_log_error "Unknown alerts subcommand: $subcmd"
            tg_alerts_usage >&2
            return "$TG_EXIT_USAGE"
            ;;
    esac
}
