# Terminal Guardian

> Your personal productivity and Linux system guardian.

Terminal Guardian (`tg`) is a modular, Linux-first, offline-first terminal application written in **Bash**, backed by **PostgreSQL** (with automatic local **SQLite** fallback & sync when offline), and optionally enhanced with a local LLM via **Ollama**.

![Terminal Guardian Productivity Dashboard](pics/photo1.png)

## Features

- **Interactive dashboard (`tg`)**: Full-screen, keyboard-driven TUI with tasks, live system metrics, focus timer, AI, reports and alerts screens. Supports Vim-style keys, `Tab` to cycle screens, and `:` command mode.
- **Tasks & categories (`tg task`, `tg category`)**: `add`, `list`, `today`, `show`, `update`, `start`, `complete`, `reopen`, `delete`, `overdue`. Deadlines accept `2026-12-01` (end of that day), `2026-12-01T18:00`, `"today 17:00"`, `tomorrow`, `+2h` or `+3d`.
- **Focus sessions (`tg focus`)**: `start`, `status`, `watch` (live countdown), `pause`, `resume`, `stop`, `history`. Sessions are persisted, so a timer started in the CLI shows up in the dashboard (and the reverse), and keeps running after you close either one.
- **Reminders (`tg reminder`)**: Schedule desktop reminders for tasks or free-form notes (`add`, `list`, `delete`, `check`).
- **System monitor (`tg system`)**: `status`, `cpu`, `memory`, `disk`, `network` (live throughput), `processes`. Add `--json` for scripting.
- **Alerts (`tg alerts`)**: `check` evaluates CPU/memory/disk thresholds (with cooldown), overdue and upcoming task deadlines, due reminders and finished focus sessions, and sends `notify-send` desktop notifications. Also `history`, `ack`, `test`, `config`, and `enable`/`disable` for the systemd user timer.
- **Reports (`tg report`)**: `daily` and `weekly` summaries of completed tasks, focus time (with a 7-day chart), categories, alerts and system load.
- **Local AI (`tg ai`)**: `chat`, `ask`, `plan`, `breakdown <id>`, `review`, `explain-system`, `models`. It runs against Ollama on loopback only, unless you opt in with `TG_OLLAMA_ALLOW_REMOTE=true`. Model output is only displayed and is never executed.
- **Database (`tg db`)**: `check`, `migrate`, `sync`, `status`. In `auto` mode Terminal Guardian falls back to local SQLite (`~/.local/share/terminal-guardian/terminal_guardian.db`) when PostgreSQL is unreachable, applies pending migrations automatically, and syncs offline changes back, including edits and deletions of previously synced rows.

## Quick start

```bash
make check-deps          # see what is installed
./bin/tg --help          # try it from the repo
make install             # installs to ~/.local/lib/terminal-guardian, command ~/.local/bin/tg
tg alerts enable         # optional: background checks every 5 minutes
```

### Common commands

```bash
tg                                              # interactive dashboard
tg task add "Finish OS lab" -p high -c Study --deadline tomorrow -e 60
tg task today                                   # what is due today
tg task start 12                                # mark in progress
tg focus start --task 12 --minutes 50 --watch   # focus with a live countdown
tg reminder add --at "today 17:00" --task 12    # desktop reminder
tg system status                                # CPU, memory, disk overview
tg report weekly                                # 7-day productivity summary
tg ai plan                                      # local AI plans the rest of your day
```

### Dashboard keys

| Key | Action |
| --- | --- |
| `1`–`6`, `A`, `?` | Dashboard, Tasks, Focus, System, AI, Reports, Alerts, Help |
| `Tab` / `Shift+Tab` | Next / previous screen |
| `j`/`k` or arrows, `g`/`G` | Move selection, first/last |
| `x` / `Enter` | Complete or reopen the selected task |
| `i` | Mark the selected task in progress |
| `a` / `e` / `d` | Add, edit, delete (delete asks for confirmation) |
| `v` / `/` | All vs. active tasks / search (Tasks screen) |
| `Space` / `S` | Start-pause-resume / stop the focus timer |
| `+` / `-`, `t` | Change the next session's length, choose its task (Focus screen) |
| `p` / `P` | Ask the local AI / plan my day (AI screen) |
| `c`, `k` | Run an alert check, acknowledge all alerts (Alerts screen) |
| `:` | Command mode: `:task add <title>`, `:task done 3`, `:focus start 25`, `:q` |
| `q` / `Esc` | Back to the dashboard (quit from the dashboard) |
| `Q` / `Ctrl+C` | Quit |

## Configuration

Settings are resolved in this order (highest first):

1. Variables exported in your environment, e.g. `TG_DB_BACKEND=sqlite tg task list`
2. A `.env` file (database settings and password) in the project root or `~/.config/terminal-guardian/.env`. See [`.env.example`](.env.example).
3. The config file `~/.config/terminal-guardian/config`, or one passed with `--config <path>`. See [`config/config.example`](config/config.example).
4. Built-in defaults

Config files are parsed as plain `KEY=value` lines and are never `source`d or `eval`'d.

| Key | Default | Purpose |
| --- | --- | --- |
| `TG_DB_BACKEND` | `auto` | `auto`, `postgres`, or `sqlite` |
| `TG_DB_HOST` / `PORT` / `NAME` / `USER` | `localhost` / `5432` / `terminal_guardian` / `tg_app` | PostgreSQL connection |
| `TG_SQLITE_PATH` | `~/.local/share/terminal-guardian/terminal_guardian.db` | Offline database |
| `TG_CPU_THRESHOLD` / `TG_MEMORY_THRESHOLD` / `TG_DISK_THRESHOLD` | `90` / `90` / `85` | Alert thresholds (%) |
| `TG_ALERT_COOLDOWN_MINUTES` | `30` | Minimum gap between repeated alerts |
| `TG_DEADLINE_WARN_HOURS` | `2` | Warn this long before a task is due |
| `TG_FOCUS_MINUTES` / `TG_BREAK_MINUTES` | `50` / `10` | Focus session and break length |
| `TG_OLLAMA_HOST` / `TG_OLLAMA_MODEL` | `http://127.0.0.1:11434` / first installed | Local AI |
| `TG_NOTIFICATION_ENABLED` | `true` | Desktop notifications |

## Project structure

```text
Universe/
├── bin/tg                      # CLI entry point and command router
├── src/
│   ├── core/                   # Config, logging, utils, validation, database (PostgreSQL + SQLite)
│   ├── productivity/           # Tasks, categories, focus sessions, reminders
│   ├── monitor/                # CPU, memory, disk, network, processes
│   ├── alerts/                 # Rules, checker, desktop notifications
│   ├── ai/                     # Ollama client, prompts, context, assistant
│   ├── reports/                # Daily and weekly summaries
│   └── ui/dashboard.sh         # Interactive TUI
├── database/
│   ├── migrations/             # Ordered PostgreSQL migrations (applied automatically)
│   └── sqlite_schema.sql       # Offline schema, including sync triggers
├── config/config.example       # Example user config
├── systemd/                    # User service + timer for `tg alerts check`
├── tests/                      # Bats test suites (isolated, never touch your real DB)
├── install.sh / uninstall.sh   # User-level install; uninstall keeps your data unless --purge
└── Makefile                    # lint, syntax, test, check-deps, install
```

## Dependencies

- **Required**: `bash` 4.3+, `sqlite3` and/or `psql`, GNU coreutils (`date -d`)
- **Recommended**: `jq` and `curl` (AI assistant), `notify-send` (desktop notifications), `systemd` (background timer)
- **Optional**: `ollama` (local AI), `shellcheck` (linting), `bats` (tests)

## Development

```bash
make syntax     # bash -n on every script
make lint       # ShellCheck
make test       # Bats suite (uses a temporary SQLite DB; .env is ignored)
```

## License

MIT — see [LICENSE](LICENSE).
