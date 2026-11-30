# Usage Guide

## Common Commands

```bash
tg                      # Launch dashboard overview
tg --help               # Show CLI usage
tg --version            # Show version
tg --config <path> ...  # Use a custom config file

tg db check             # Verify PostgreSQL connection
tg db migrate           # Apply pending SQL migrations
tg db status            # Show applied migrations

tg task --help          # Task management commands
tg focus --help         # Focus session commands
tg system --help        # Linux system monitoring commands
tg alerts --help        # Alert rules and history commands
tg ai --help            # Optional local Ollama AI commands
tg report --help        # Daily and weekly report commands
```

## Configuration

Copy `config/config.example` to `~/.config/terminal-guardian/config` and restrict permissions:

```bash
chmod 600 ~/.config/terminal-guardian/config
```
