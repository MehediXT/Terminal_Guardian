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
BASH_COMPLETION_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions"
ZSH_COMPLETION_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/zsh/site-functions"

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

# Command that installs the sqlite3 CLI with this system's package manager.
sqlite_install_cmd() {
    if command -v apt-get >/dev/null 2>&1; then
        echo "apt-get install -y sqlite3 || { apt-get update && apt-get install -y sqlite3; }"
    elif command -v dnf >/dev/null 2>&1; then
        echo "dnf install -y sqlite"
    elif command -v pacman >/dev/null 2>&1; then
        echo "pacman -S --needed --noconfirm sqlite"
    elif command -v zypper >/dev/null 2>&1; then
        echo "zypper --non-interactive install sqlite3"
    elif command -v apk >/dev/null 2>&1; then
        echo "apk add sqlite"
    fi
}

# Without PostgreSQL every feature runs on SQLite, which needs the sqlite3
# command. Install it when it is missing so the app works with no setup.
#   TG_INSTALL_DEPS=yes  install without asking    TG_INSTALL_DEPS=no  never install
# With neither, ask when run from a terminal; scripts and CI are never sent to sudo.
ensure_sqlite() {
    command -v sqlite3 >/dev/null 2>&1 && return 0

    local cmd answer="${TG_INSTALL_DEPS:-}"
    cmd="$(sqlite_install_cmd)"
    if [[ -z "$cmd" ]]; then
        echo "WARNING: sqlite3 is not installed and no known package manager was found."
        echo "         Install SQLite's command-line tool (sqlite3) to store your data."
        return 0
    fi

    local sudo=""
    if (( EUID != 0 )); then
        if ! command -v sudo >/dev/null 2>&1; then
            echo "WARNING: sqlite3 is not installed. As root, run: $cmd"
            return 0
        fi
        sudo="sudo"
    fi
    # What to show the user: the plain install command, without the apt retry.
    local shown="${sudo:+sudo }${cmd%% ||*}"

    if [[ -z "$answer" && -t 0 ]]; then
        read -r -p "sqlite3 is needed to store your data. Install it now ($shown)? [Y/n] " answer
        [[ -z "$answer" || "$answer" == [Yy]* ]] && answer="yes"
    fi
    if [[ "$answer" != "yes" ]]; then
        echo "WARNING: sqlite3 is not installed; tg cannot store data until it is."
        echo "         Install it with: $shown"
        return 0
    fi

    echo "Installing sqlite3..."
    local -a run=(sh -c "$cmd")
    [[ -n "$sudo" ]] && run=(sudo "${run[@]}")
    if "${run[@]}" && command -v sqlite3 >/dev/null 2>&1; then
        echo "Installed sqlite3 $(sqlite3 --version | cut -d' ' -f1)."
    else
        echo "WARNING: installing sqlite3 failed. Install it with: $shown"
    fi
    return 0
}

main() {
    ensure_sqlite

    mkdir -p "$BIN_DIR" "$DATA_DIR" "$CONFIG_DIR" "$SYSTEMD_USER_DIR" "$(dirname "$APP_DIR")"
    chmod 700 "$CONFIG_DIR"

    # Fresh copy of the application code (no stale files from older versions).
    local staging
    staging="$(mktemp -d "$(dirname "$APP_DIR")/.tg-install.XXXXXX")"
    cp -r "$SCRIPT_DIR/bin" "$SCRIPT_DIR/src" "$SCRIPT_DIR/database" "$SCRIPT_DIR/completions" "$staging/"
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

    # Tab completion: bash-completion loads this folder on its own; zsh needs
    # it in fpath (see the note printed below).
    mkdir -p "$BASH_COMPLETION_DIR" "$ZSH_COMPLETION_DIR"
    cp "$SCRIPT_DIR/completions/tg.bash" "$BASH_COMPLETION_DIR/tg"
    cp "$SCRIPT_DIR/completions/_tg" "$ZSH_COMPLETION_DIR/_tg"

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
    echo "Tab completion: installed for bash and zsh. For zsh, add this line to ~/.zshrc"
    echo "  before 'compinit' (or before oh-my-zsh is loaded), then open a new terminal:"
    echo "  fpath=($ZSH_COMPLETION_DIR \$fpath)"
}

main "$@"
