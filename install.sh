#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="${BIN_DIR:-$PREFIX/bin}"
SHARE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/terminal-guardian"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/terminal-guardian"
SYSTEMD_USER_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

main() {
    mkdir -p "$BIN_DIR" "$SHARE_DIR" "$CONFIG_DIR" "$SYSTEMD_USER_DIR"
    chmod 700 "$CONFIG_DIR"

    cp -r "$SCRIPT_DIR/src" "$SHARE_DIR/"
    cp -r "$SCRIPT_DIR/database" "$SHARE_DIR/"
    cp -r "$SCRIPT_DIR/bin" "$SHARE_DIR/"
    chmod +x "$SHARE_DIR/bin/tg"

    ln -sfn "$SHARE_DIR/bin/tg" "$BIN_DIR/tg"

    if [[ ! -f "$CONFIG_DIR/config" ]]; then
        cp "$SCRIPT_DIR/config/config.example" "$CONFIG_DIR/config"
        chmod 600 "$CONFIG_DIR/config"
        echo "Created default config at $CONFIG_DIR/config (mode 0600)."
    else
        echo "Preserved existing config at $CONFIG_DIR/config."
    fi

    cp "$SCRIPT_DIR/systemd/guardian.service" "$SYSTEMD_USER_DIR/terminal-guardian.service"
    cp "$SCRIPT_DIR/systemd/guardian.timer" "$SYSTEMD_USER_DIR/terminal-guardian.timer"

    echo "Installed Terminal Guardian to $BIN_DIR/tg"
    echo "Ensure $BIN_DIR is in your PATH."
}

main "$@"
