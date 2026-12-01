#!/usr/bin/env bash
# User-level installer for Terminal Guardian.
#
# Layout:
#   $PREFIX/lib/terminal-guardian   application code (replaced on every install)
#   $PREFIX/bin/tg                  symlink to the CLI
#   ~/.config/terminal-guardian     config (+ optional .env), never overwritten
#   ~/.local/share/terminal-guardian  user data (SQLite DB), never touched
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="${BIN_DIR:-$PREFIX/bin}"
APP_DIR="${APP_DIR:-$PREFIX/lib/terminal-guardian}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/terminal-guardian"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/terminal-guardian"
SYSTEMD_USER_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

write_default_config() {
    cat <<'EOF'
# ~/.config/terminal-guardian/config  (keep this file mode 600)
# Database credentials belong in ~/.config/terminal-guardian/.env or ~/.pgpass.

TG_DB_BACKEND="auto"
TG_DB_HOST="localhost"
TG_DB_PORT="5432"
TG_DB_NAME="terminal_guardian"
TG_DB_USER="tg_app"

TG_CPU_THRESHOLD="90"
TG_MEMORY_THRESHOLD="90"
TG_DISK_THRESHOLD="85"
TG_ALERT_COOLDOWN_MINUTES="30"
TG_DEADLINE_WARN_HOURS="2"

TG_FOCUS_MINUTES="50"
TG_BREAK_MINUTES="10"

TG_OLLAMA_HOST="http://127.0.0.1:11434"
TG_OLLAMA_MODEL=""

TG_NOTIFICATION_ENABLED="true"
TG_LOG_LEVEL="info"
EOF
}

main() {
    mkdir -p "$BIN_DIR" "$DATA_DIR" "$CONFIG_DIR" "$SYSTEMD_USER_DIR" "$(dirname "$APP_DIR")"
    chmod 700 "$CONFIG_DIR"

    # Fresh copy of the application code (no stale files from older versions).
    local staging
    staging="$(mktemp -d "$(dirname "$APP_DIR")/.tg-install.XXXXXX")"
    cp -r "$SCRIPT_DIR/bin" "$SCRIPT_DIR/src" "$SCRIPT_DIR/database" "$staging/"
    chmod +x "$staging/bin/tg"
    rm -rf "$APP_DIR"
    mv "$staging" "$APP_DIR"

    # Versions <= 0.1 installed code into the data dir; remove only that code.
    local legacy
    for legacy in bin src database; do
        if [[ -d "$DATA_DIR/$legacy" ]]; then
            rm -rf "${DATA_DIR:?}/$legacy"
            echo "Removed legacy code directory $DATA_DIR/$legacy (your data was kept)."
        fi
    done

    ln -sfn "$APP_DIR/bin/tg" "$BIN_DIR/tg"

    if [[ ! -f "$CONFIG_DIR/config" ]]; then
        if [[ -f "$SCRIPT_DIR/config/config.example" ]]; then
            cp "$SCRIPT_DIR/config/config.example" "$CONFIG_DIR/config"
        else
            write_default_config > "$CONFIG_DIR/config"
        fi
        chmod 600 "$CONFIG_DIR/config"
        echo "Created default config at $CONFIG_DIR/config (mode 0600)."
    else
        echo "Preserved existing config at $CONFIG_DIR/config."
    fi

    # Point the systemd unit at the actual install location.
    sed "s|^ExecStart=.*|ExecStart=$BIN_DIR/tg alerts check --quiet|" \
        "$SCRIPT_DIR/systemd/guardian.service" > "$SYSTEMD_USER_DIR/terminal-guardian.service"
    cp "$SCRIPT_DIR/systemd/guardian.timer" "$SYSTEMD_USER_DIR/terminal-guardian.timer"
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user daemon-reload 2>/dev/null || true
    fi

    echo "Installed Terminal Guardian to $APP_DIR (command: $BIN_DIR/tg)"
    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *) echo "NOTE: $BIN_DIR is not in your PATH; add it to your shell profile." ;;
    esac
    echo "Next steps:"
    echo "  tg db check          # verify the database (falls back to SQLite automatically)"
    echo "  tg alerts enable     # background checks every 5 minutes (systemd user timer)"
}

main "$@"
