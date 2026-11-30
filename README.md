# Terminal Guardian

> Your personal productivity and Linux system guardian.

Terminal Guardian (`tg`) is a modular, Linux-first, offline-first terminal application written in **Bash**, backed by **PostgreSQL** (with automatic local **SQLite** fallback & sync when offline), and optionally enhanced with a local LLM via **Ollama**.

![Terminal Guardian Productivity Dashboard](Terminal%20Guardian%20Productivity%20Dashboard.png)

## Features

- **Productivity Manager (`tg task`, `tg category`)**: Manage tasks (`add`, `list`, `today`, `show`, `update`, `complete`, `reopen`, `delete`, `overdue`) and categories (`list`, `add`, `delete`) backed by PostgreSQL.
- **Focus Manager (`tg focus`)**: Track deliberate focus sessions tied to tasks (`start`, `pause`, `resume`, `stop`, `history`).
- **Linux System Monitor (`tg system`)**: Inspect `status`, `cpu`, `memory`, `disk`, `network`, and `processes`.
- **Alerts & Notifications (`tg alerts`)**: Manage alert rules and history (`list`, `history`, `config`, `check`) with `notify-send` desktop notifications and `systemd` user timer support.
- **Local AI Assistant (`tg ai`)**: Optional Ollama integration (`chat`, `plan`, `breakdown`, `review`, `explain-system`) running locally without sending data to cloud APIs.
- **Reports & Analytics (`tg report`)**: Generate `daily` and `weekly` productivity and system summaries.
- **Database Management (`tg db`)**: Check, migrate, sync, and inspect database status (`check`, `migrate`, `sync`, `status`). In `auto` mode, falls back to local SQLite (`~/.local/share/terminal-guardian/terminal_guardian.db`) when PostgreSQL is unavailable and syncs offline data once PostgreSQL connects.

## Project Structure

```text
Terminal_Guardian/
├── bin/tg                                         # CLI entry point and command router
├── src/
│   ├── core/                                      # Config, logging, utils, validation, database
│   ├── productivity/                              # Tasks, categories, focus sessions, reminders
│   ├── monitor/                                   # CPU, memory, disk, network, processes
│   ├── alerts/                                    # Rules, checker, desktop notifications
│   ├── ai/                                        # Ollama client, prompts, context, assistant
│   └── reports/                                   # Daily and weekly summaries
├── database/
│   ├── migrations/                                # Ordered PostgreSQL SQL migrations
│   └── seeds/                                     # Optional seed scripts
├── systemd/                                       # User service and timer units
├── tests/                                         # Bats-core test suites
├── Terminal Guardian Productivity Dashboard.png   # Dashboard preview image
├── install.sh                                     # User-level installation script
├── uninstall.sh                                   # User-level uninstallation script
├── Makefile                                       # Lint, test, dependency check, install targets
├── LICENSE                                        # MIT license
└── README.md
```

## Dependencies

- **Required**: `bash`, `sqlite3` (or `psql` for PostgreSQL), `jq`, `curl`, `notify-send`
- **Optional**: `ollama` (local AI assistant), `shellcheck` (linting), `bats` (test runner)

Check what is installed on your machine:

```bash
make check-deps
```

## Quick Start

```bash
# Check dependencies
make check-deps

# View CLI help
./bin/tg --help

# Install locally to ~/.local/bin/tg
make install
```

### Common Commands

```bash
tg                                       # Launch Terminal Guardian dashboard
tg db check                              # Verify PostgreSQL connection
tg db migrate                            # Run database migrations
tg task today                            # List today's tasks
tg focus start --task 12 --minutes 50    # Start a 50-minute focus session
tg system status                         # Show CPU, memory, and disk overview
tg alerts check                          # Evaluate configured alert rules
tg report daily                          # View daily summary
```

## Development

```bash
make lint       # Run ShellCheck on all bash scripts
make test       # Run Bats test suite
make uninstall  # Uninstall Terminal Guardian for current user
```

## License

MIT — see [LICENSE](LICENSE).
