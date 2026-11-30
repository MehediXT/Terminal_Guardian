# Terminal Guardian

> Your personal productivity and Linux system guardian.

Terminal Guardian (`tg`) is a modular, Linux-first, offline-first terminal application written in **Bash**, backed by **PostgreSQL**, and optionally enhanced with a local LLM via **Ollama**.

## Features

- **Productivity Manager** (`tg task`): Tasks, categories, priorities, statuses, deadlines, and completion history.
- **Focus Manager** (`tg focus`): Deliberate work sessions tied to tasks with reliable duration tracking.
- **Linux System Monitor** (`tg system`): Read-only monitoring of CPU, memory, disk, network, processes, and battery via `/proc`, `/sys`, and GNU/Linux tools.
- **Alerts & Notifications** (`tg alerts`): Configurable thresholds, cooldowns, alert history, `notify-send` alerts, and `systemd` user timer support.
- **Local AI Assistant** (`tg ai`): Optional Ollama integration for daily planning, task breakdown, review, and system explanations without executing shell commands or sending data to cloud APIs.
- **Reports & Analytics** (`tg report`): Daily and weekly productivity and system summaries.

## Project Structure

```text
terminal-guardian/
├── bin/tg                  # CLI entry point and command router
├── src/
│   ├── core/               # Config, logging, utils, validation, database
│   ├── productivity/       # Tasks, categories, focus sessions, reminders
│   ├── monitor/            # CPU, memory, disk, network, processes
│   ├── alerts/             # Rules, threshold checker, desktop notifications
│   ├── ai/                 # Ollama client, prompts, context, assistant
│   └── reports/            # Daily and weekly summaries
├── database/
│   ├── migrations/         # Ordered PostgreSQL SQL migrations
│   └── seeds/              # Optional seed scripts
├── config/                 # Example configuration template
├── systemd/                # User service and timer units
├── tests/                  # Bats-core test suites
├── docs/                   # Architecture, database design, and usage docs
├── install.sh              # User-level installation script
├── uninstall.sh            # User-level uninstallation script
└── Makefile                # Lint, test, dependency check, install targets
```

## Quick Start

```bash
# Check dependencies
make check-deps

# View CLI help
./bin/tg --help

# Install locally to ~/.local/bin/tg
./install.sh
```

See [docs/architecture.md](docs/architecture.md), [docs/database-design.md](docs/database-design.md), and [docs/usage.md](docs/usage.md) for detailed documentation, and [terminal_guardian_project_spec.md](terminal_guardian_project_spec.md) for the full project specification.

## License

MIT — see [LICENSE](LICENSE).
