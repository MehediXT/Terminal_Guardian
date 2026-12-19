#!/usr/bin/env bash
# Configuration defaults and safe key=value loader for Terminal Guardian.
#
# Precedence (highest first):
#   1. Variables already exported in the environment (e.g. TG_DB_BACKEND=sqlite tg ...)
#   2. Project/config-dir .env file (database settings only)
#   3. Config file (~/.config/terminal-guardian/config or --config <path>)
#   4. Built-in defaults

if [[ -n "${_TG_CORE_CONFIG_LOADED:-}" ]]; then
    return 0
fi
readonly _TG_CORE_CONFIG_LOADED=1

# Snapshot TG_* variables that were exported by the caller so that config
# files never silently override an explicit environment setting.
declare -gA _TG_ENV_PRESET=()
_tg_config_snapshot_env() {
    local name
    while IFS= read -r name; do
        if [[ "$name" == TG_* ]]; then
            _TG_ENV_PRESET["$name"]=1
        fi
    done < <(compgen -e)
    return 0
}
_tg_config_snapshot_env

# Returns 0 when the key was explicitly provided via the environment.
tg_config_is_env_preset() {
    [[ -n "${_TG_ENV_PRESET[$1]:-}" ]]
}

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
    TG_DEADLINE_WARN_HOURS="${TG_DEADLINE_WARN_HOURS:-2}"

    # Focus defaults
    TG_FOCUS_MINUTES="${TG_FOCUS_MINUTES:-50}"
    TG_BREAK_MINUTES="${TG_BREAK_MINUTES:-10}"
    TG_LONG_BREAK_MINUTES="${TG_LONG_BREAK_MINUTES:-20}"
    TG_LONG_BREAK_EVERY="${TG_LONG_BREAK_EVERY:-4}"
    TG_AUTO_BREAK="${TG_AUTO_BREAK:-true}"
    TG_FOCUS_PRESETS="${TG_FOCUS_PRESETS:-quick:15 pomodoro:25 deep:50 long:90}"
    TG_SOUND_ENABLED="${TG_SOUND_ENABLED:-true}"
    TG_SOUND_FILE="${TG_SOUND_FILE:-}"

    # Diary: evening reminder time (HH:MM, 24h) when today's page is empty; empty = off
    TG_DIARY_REMIND_AT="${TG_DIARY_REMIND_AT:-}"

    # Calendar: first day of the week (sun, mon or sat)
    TG_CALENDAR_WEEK_START="${TG_CALENDAR_WEEK_START:-sun}"

    # Dashboard theme: default, nord, gruvbox or mono
    TG_UI_THEME="${TG_UI_THEME:-default}"
    # Interactive SGR mouse support (click tabs/rows, scroll wheel)
    TG_UI_MOUSE="${TG_UI_MOUSE:-true}"

    # Local AI (Ollama)
    TG_OLLAMA_HOST="${TG_OLLAMA_HOST:-http://127.0.0.1:11434}"
    TG_OLLAMA_MODEL="${TG_OLLAMA_MODEL:-}"
    TG_OLLAMA_TIMEOUT="${TG_OLLAMA_TIMEOUT:-120}"
    TG_OLLAMA_ALLOW_REMOTE="${TG_OLLAMA_ALLOW_REMOTE:-false}"
    # How long a model stays in RAM after a request (Ollama duration: 5m, 30s, 0, -1)
    TG_OLLAMA_KEEP_ALIVE="${TG_OLLAMA_KEEP_ALIVE:-5m}"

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
        TG_DEADLINE_WARN_HOURS|\
        TG_FOCUS_MINUTES|TG_BREAK_MINUTES|TG_CALENDAR_WEEK_START|TG_UI_THEME|TG_UI_MOUSE|\
        TG_LONG_BREAK_MINUTES|TG_LONG_BREAK_EVERY|TG_AUTO_BREAK|TG_FOCUS_PRESETS|\
        TG_SOUND_ENABLED|TG_SOUND_FILE|TG_DIARY_REMIND_AT|\
        TG_OLLAMA_HOST|TG_OLLAMA_MODEL|TG_OLLAMA_TIMEOUT|TG_OLLAMA_ALLOW_REMOTE|TG_OLLAMA_KEEP_ALIVE|\
        TG_NOTIFICATION_ENABLED|TG_LOG_LEVEL|TG_LOG_FILE)
            if tg_config_is_env_preset "$key"; then
                tg_log_debug "Config key $key ignored (set in environment)."
                return 0
            fi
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
    if [[ -n "${1:-}" ]]; then
        if [[ ! -f "$cfg" ]]; then
            tg_log_error "Configuration file not found: $cfg"
            return "$TG_EXIT_USAGE"
        fi
        TG_CONFIG_FILE="$cfg"
    fi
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
            # Quoted value: take what is inside the quotes (a trailing
            # "# comment" after the closing quote is ignored). Unquoted: drop
            # an inline " # comment". Never eval'ed.
            if [[ "$val" =~ ^\"([^\"]*)\"([[:space:]]*(#.*)?)$ || "$val" =~ ^\'([^\']*)\'([[:space:]]*(#.*)?)$ ]]; then
                val="${BASH_REMATCH[1]}"
            elif [[ "$val" =~ ^([^#]*[^[:space:]#])[[:space:]]+#.*$ ]]; then
                val="${BASH_REMATCH[1]}"
            elif [[ "$val" == \#* ]]; then
                val=""
            fi
            _tg_config_assign_allowed_key "$key" "$val"
        else
            tg_log_warn "Skipping malformed config line in $cfg"
        fi
    done < "$cfg"

    # Derived default: keep the SQLite file in the data dir unless overridden.
    if [[ -z "${TG_SQLITE_PATH:-}" ]]; then
        TG_SQLITE_PATH="$TG_DATA_DIR/terminal_guardian.db"
    fi
}

# Persist one setting in the user config file (creating it with mode 600 when
# missing). Only keys from the allow-list are accepted and values are written
# quoted on a single line; the file is still parsed, never sourced.
#   tg_config_set_value <KEY> <value>
tg_config_set_value() {
    local key="$1" val="$2"
    case "$key" in
        TG_OLLAMA_MODEL|TG_UI_THEME|TG_CALENDAR_WEEK_START|TG_DIARY_REMIND_AT) ;;
        *)
            tg_log_error "Refusing to save unsupported config key: $key"
            return "$TG_EXIT_VALIDATION"
            ;;
    esac
    if [[ "$val" == *[$'\n\r"']* ]]; then
        tg_log_error "Invalid value for $key."
        return "$TG_EXIT_VALIDATION"
    fi

    local cfg="${TG_CONFIG_FILE:-${TG_CONFIG_DIR}/config}"
    local dir="${cfg%/*}"
    [[ "$dir" == "$cfg" ]] && dir="."
    mkdir -p "$dir" || return "$TG_EXIT_ERROR"
    if [[ ! -f "$cfg" ]]; then
        ( umask 077; : > "$cfg" ) || return "$TG_EXIT_ERROR"
    fi

    local tmp line found="false"
    tmp="$(mktemp "${cfg}.XXXXXX")" || return "$TG_EXIT_ERROR"
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" =~ ^[[:space:]]*${key}= ]]; then
            if [[ "$found" == "false" ]]; then
                printf '%s="%s"\n' "$key" "$val" >> "$tmp"
                found="true"
            fi
            continue
        fi
        printf '%s\n' "$line" >> "$tmp"
    done < "$cfg"
    [[ "$found" == "false" ]] && printf '%s="%s"\n' "$key" "$val" >> "$tmp"
    chmod --reference="$cfg" "$tmp" 2>/dev/null || chmod 600 "$tmp"
    mv -f "$tmp" "$cfg" || { rm -f "$tmp"; return "$TG_EXIT_ERROR"; }
    printf -v "$key" '%s' "$val"
    return 0
}
