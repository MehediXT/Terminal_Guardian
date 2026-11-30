#!/usr/bin/env bash
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="${BIN_DIR:-$PREFIX/bin}"
SHARE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/terminal-guardian"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/terminal-guardian"
SYSTEMD_USER_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

main() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user disable --now terminal-guardian.timer 2>/dev/null || true
    fi

    rm -f "$BIN_DIR/tg"
    rm -f "$SYSTEMD_USER_DIR/terminal-guardian.service"
    rm -f "$SYSTEMD_USER_DIR/terminal-guardian.timer"
    rm -rf "$SHARE_DIR"

    echo "Removed Terminal Guardian binaries and systemd unit files."
    echo "User configuration preserved at: $CONFIG_DIR"
    echo "Remove it manually if you no longer need it: rm -rf \"$CONFIG_DIR\""
}

main "$@"
