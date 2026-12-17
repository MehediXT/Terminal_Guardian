#!/usr/bin/env bash
# User-level uninstaller for Terminal Guardian.
# Your data (SQLite database) and configuration are kept unless you pass --purge.
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="${BIN_DIR:-$PREFIX/bin}"
APP_DIR="${APP_DIR:-$PREFIX/lib/terminal-guardian}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/terminal-guardian"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/terminal-guardian"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/terminal-guardian"
SYSTEMD_USER_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

main() {
    local purge="false"
    case "${1:-}" in
        --purge) purge="true" ;;
        "") ;;
        *) echo "Usage: $0 [--purge]" >&2; exit 2 ;;
    esac

    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user disable --now terminal-guardian.timer 2>/dev/null || true
    fi

    rm -f "$BIN_DIR/tg"
    rm -f "${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions/tg"
    rm -f "${XDG_DATA_HOME:-$HOME/.local/share}/zsh/site-functions/_tg"
    rm -f "$SYSTEMD_USER_DIR/terminal-guardian.service"
    rm -f "$SYSTEMD_USER_DIR/terminal-guardian.timer"
    rm -rf "$APP_DIR"
    # Code installed by versions <= 0.1 lived inside the data dir.
    rm -rf "${DATA_DIR:?}/bin" "${DATA_DIR:?}/src" "${DATA_DIR:?}/database"
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user daemon-reload 2>/dev/null || true
    fi
    echo "Removed Terminal Guardian program files, tab completion and systemd units."

    if [[ "$purge" == "true" ]]; then
        local reply=""
        read -r -p "Permanently delete your tasks database ($DATA_DIR), state and config? [y/N]: " reply || true
        if [[ "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]; then
            rm -rf "$DATA_DIR" "$STATE_DIR" "$CONFIG_DIR"
            echo "Deleted data, state and configuration."
            return 0
        fi
        echo "Kept your data."
    fi

    echo "Your data was kept:   $DATA_DIR"
    echo "Your config was kept: $CONFIG_DIR"
    echo "Run '$0 --purge' to delete them as well."
}

main "$@"
