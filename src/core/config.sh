#!/usr/bin/env bash
# Configuration defaults and safe key=value loader for Terminal Guardian.

if [[ -n "${_TG_CORE_CONFIG_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_CONFIG_LOADED=1

tg_config_set_defaults() {
    TG_CONFIG_DIR="${TG_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/terminal-guardian}"
    TG_DATA_DIR="${TG_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/terminal-guardian}"
    TG_STATE_DIR="${TG_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/terminal-guardian}"
    TG_CONFIG_FILE="${TG_CONFIG_FILE:-$TG_CONFIG_DIR/config}"
    TG_LOG_FILE="${TG_LOG_FILE:-$TG_STATE_DIR/terminal-guardian.log}"

    # Database settings (auto = PostgreSQL when reachable, otherwise local SQLite)
    TG_DB_BACKEND="${TG_DB_BACKEND:-auto}"
    TG_SQLITE_PATH="${TG_SQLITE_PATH:-$TG_DATA_DIR/terminal_guardian.db}"
    TG_DB_HOST="${TG_DB_HOST:-localhost}"
    TG_DB_PORT="${TG_DB_PORT:-5432}"
    TG_DB_NAME="${TG_DB_NAME:-terminal_guardian}"
    TG_DB_USER="${TG_DB_USER:-tg_app}"

    # Alert thresholds
    TG_CPU_THRESHOLD="${TG_CPU_THRESHOLD:-90}"
    TG_MEMORY_THRESHOLD="${TG_MEMORY_THRESHOLD:-90}"
    TG_DISK_THRESHOLD="${TG_DISK_THRESHOLD:-85}"
    TG_ALERT_COOLDOWN_MINUTES="${TG_ALERT_COOLDOWN_MINUTES:-30}"

    # Focus defaults
    TG_FOCUS_MINUTES="${TG_FOCUS_MINUTES:-50}"
    TG_BREAK_MINUTES="${TG_BREAK_MINUTES:-10}"

    # Local AI (Ollama)
    TG_OLLAMA_HOST="${TG_OLLAMA_HOST:-http://127.0.0.1:11434}"
    TG_OLLAMA_MODEL="${TG_OLLAMA_MODEL:-}"

    # Desktop notifications
    TG_NOTIFICATION_ENABLED="${TG_NOTIFICATION_ENABLED:-true}"
}

_tg_config_assign_allowed_key() {
    local key="$1"
    local val="$2"

    case "$key" in
        TG_DB_BACKEND|TG_SQLITE_PATH|\
        TG_DB_HOST|TG_DB_PORT|TG_DB_NAME|TG_DB_USER|\
        TG_CPU_THRESHOLD|TG_MEMORY_THRESHOLD|TG_DISK_THRESHOLD|TG_ALERT_COOLDOWN_MINUTES|\
        TG_FOCUS_MINUTES|TG_BREAK_MINUTES|\
        TG_OLLAMA_HOST|TG_OLLAMA_MODEL|\
        TG_NOTIFICATION_ENABLED|TG_LOG_LEVEL|TG_LOG_FILE)
            printf -v "$key" '%s' "$val"
            ;;
        *)
            tg_log_warn "Ignoring unknown configuration key: $key"
            ;;
    esac
}

tg_config_load() {
    tg_config_set_defaults

    local cfg="${1:-$TG_CONFIG_FILE}"
    if [[ ! -f "$cfg" ]]; then
        tg_log_debug "Configuration file not found ($cfg); using defaults."
        return 0
    fi

    local perms
    perms="$(stat -c '%a' "$cfg" 2>/dev/null || true)"
    if [[ -n "$perms" && "$perms" != "600" && "$perms" != "400" ]]; then
        tg_log_warn "Config file $cfg has permissions $perms; recommended 600."
    fi

    local line key val
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="$(tg_trim "$line")"
        [[ -z "$line" || "$line" == \#* ]] && continue
        if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            val="${BASH_REMATCH[2]}"
            val="$(tg_trim "$val")"
            # Strip matching surrounding single or double quotes without eval
            if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then
                val="${BASH_REMATCH[1]}"
            fi
            _tg_config_assign_allowed_key "$key" "$val"
        else
            tg_log_warn "Skipping malformed config line in $cfg"
        fi
    done < "$cfg"
}
